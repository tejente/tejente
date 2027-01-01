defmodule TejenteWeb.Composition do
  @moduledoc """
  The composition root of the core for a request: the `Deps` of one network (ADR-031). Persistence
  is Ecto (`Tejente.Knowledge.Infrastructure.Stores`); areas and access come from the network's
  configuration, carried in the `handle` of the scope; the adapters that are not persistence are
  the ones in `config :tejente_web, #{inspect(__MODULE__)}` (embedder, llm, vault,
  notifier, reader, fetcher), defaulting to the local ones until C2 provides the real ones.
  """
  alias Tejente.Knowledge.AccessRequests.Application.ActiveGrants
  alias Tejente.Knowledge.ExternalSystems.Infrastructure.HttpSender
  alias Tejente.Knowledge.Infrastructure.ExportWorker
  alias Tejente.Knowledge.Infrastructure.Stores
  alias Tejente.Knowledge.Secrets.Infrastructure.VaultKeyCipher
  alias Tejente.Knowledge.Shared.Application.{Deps, Permissions}
  alias Tejente.Knowledge.Shared.Domain.{NetworkConfig, Scope}
  alias Tejente.Knowledge.Shared.Infrastructure
  alias Tejente.Networks.Networks.Application.LoadNetworkConfig
  alias Tejente.Networks.Settings.Application.AreaOpenNow
  alias Tejente.Shared.{Actor, Authorization}

  @defaults [
    embedder: Infrastructure.HashingEmbedder,
    llm: Infrastructure.NoLlm,
    judge: Infrastructure.NoJudge,
    vault: Infrastructure.NoVault,
    notifier: TejenteWeb.DocumentNotifier,
    follow_mailer: TejenteWeb.WorkflowMailer,
    webhooks: HttpSender,
    administrators: TejenteWeb.NetworkAdministrators,
    network_source: TejenteWeb.NetworkSource,
    package_seal: Infrastructure.ProtectedPackage,
    export_notifier: TejenteWeb.ExportNotifier,
    notice_edge: TejenteWeb.NoticeEdge,
    reader: Infrastructure.NoReader,
    fetcher: Infrastructure.NoFetcher
  ]

  @doc """
  Who an AI call is charged to (ADR-048): the member of the network and, when the call came with
  an API key, the key's id and name. Metering only: never an authorization input.
  """
  @spec caller(map(), Actor.t() | nil) :: map()
  def caller(member, %Actor{kind: :agent, id: id, label: label}),
    do: %{actor: member.actor.id, api_key_id: id, api_key_name: label}

  def caller(member, _actor), do: %{actor: member.actor.id}

  @doc "The media types `ingest` reads, each with its extension, as the configured reader lists them."
  @spec readable_types() :: [{String.t(), String.t()}]
  def readable_types,
    do:
      Keyword.merge(@defaults, Application.get_env(:tejente_web, __MODULE__, []))[:reader].types()

  @doc "The validated configuration of a network (`:error` when it cannot be served)."
  @spec load_config(String.t()) :: {:ok, NetworkConfig.t(), atom()} | {:error, term()}
  def load_config(network_id) do
    with {:ok, config, status, _name} <- load_named(network_id), do: {:ok, config, status}
  end

  @doc "`load_config/1` and the name of the network, for a page of it with no member (ADR-153)."
  @spec load_named(String.t()) ::
          {:ok, NetworkConfig.t(), atom(), String.t()} | {:error, term()}
  def load_named(network_id) do
    with {:ok, %{status: status, areas: areas, actors: actors, defaults: defaults} = loaded} <-
           LoadNetworkConfig.run(network_id),
         {:ok, config} <- config(areas, actors, defaults, loaded.matrix) do
      config = %{config | grants: grants(network_id), role_catalog: loaded.roles}
      {:ok, config, status, loaded.name}
    end
  end

  @doc """
  The deps to ask whether a network has an open link (`KnownLink`, FM79): nothing of the network is read
  to build them.
  """
  @spec link_deps(String.t()) :: Deps.t()
  def link_deps(network_id),
    do: %Deps{scope: Scope.new(network_id), forms: Stores.postgres().forms}

  # The access grants not yet closed (ADR-069): their end is checked on every calculation, not here.
  defp grants(network_id) do
    ActiveGrants.run(%Deps{
      scope: Scope.new(network_id),
      access_requests: Stores.postgres().access_requests
    })
  end

  # A network that has no areas yet still has members.
  defp config([], actors, defaults, _matrix) do
    {:ok,
     %NetworkConfig{
       actors: Map.new(actors, &{&1["id"], actor(&1)}),
       expiry_warning: defaults["expiryWarning"],
       pointer_freshness_days: defaults["pointerFreshnessDays"],
       pointer_unanswered_days: defaults["pointerUnansweredDays"],
       pointer_suggestion_threshold: defaults["pointerSuggestionThreshold"]
     }}
  end

  defp config(areas, actors, defaults, matrix),
    do:
      NetworkConfig.parse(%{
        "areas" => areas,
        "actors" => actors,
        "defaults" => defaults,
        "matrix" => matrix
      })

  defp actor(a) do
    actor = %{id: a["id"], kind: String.to_existing_atom(a["kind"]), roles: a["roles"]}
    actor = if a["admin"] == true, do: Map.put(actor, :admin, true), else: actor
    if a["awaiting"] == true, do: Map.put(actor, :awaiting, true), else: actor
  end

  @doc "The deps of a network for a scheduled run (`config :tejente_knowledge, Scheduler, deps: {m, f}`)."
  @spec scheduled_deps(String.t()) :: Deps.t()
  def scheduled_deps(network_id) do
    {:ok, config, _status} = load_config(network_id)
    deps(network_id, config, caller: %{actor: "system"})
  end

  @doc """
  The adapters the system check probes (ON5): those the application works with. `judge?` says whether answers are
  judged with a model of OpenRouter (AIK2).
  """
  @spec probes() :: %{vault: module(), ai: module(), judge?: boolean()}
  def probes do
    adapters = Keyword.merge(@defaults, Application.get_env(:tejente_web, __MODULE__, []))

    %{
      vault: adapters[:vault],
      ai: Keyword.get(adapters, :ai_probe, Infrastructure.NoAiProbe),
      judge?: adapters[:judge] == Infrastructure.OpenRouterDecisions
    }
  end

  @doc """
  The deps of `network_id` with its configuration loaded.

  `opts`: `caller:` attributes external AI calls to a member (and an API key); `overrides:` injects
  adapters (tests). An existing caller in the scope is metering metadata, never a permission.
  `acting: {member_actor_id, actor}` is who really asks: when it is a key, the member never goes above
  what the key allows (RP16). Every edge that serves a key passes it.
  """
  @spec deps(String.t(), NetworkConfig.t(), keyword()) :: Deps.t()
  def deps(network_id, %NetworkConfig{} = config, opts \\ []) do
    caller = Keyword.get(opts, :caller)
    overrides = Keyword.get(opts, :overrides, [])
    config = limit(config, Keyword.get(opts, :acting))

    adapters =
      [exports_off: exports_off?()]
      |> Keyword.merge(@defaults)
      |> Keyword.merge(Application.get_env(:tejente_web, __MODULE__, []))
      |> Keyword.merge(overrides)
      # not a part of the deps of a network: only `probes/0` reads it
      |> Keyword.delete(:ai_probe)

    # the clock the end of an access grant is compared with is the one of these deps (ADR-069)
    config = %{config | clock: Keyword.get(adapters, :clock, Infrastructure.SystemClock)}

    struct!(
      %Deps{
        scope: Scope.new(network_id, config, caller),
        config: Map.merge(Deps.default_config(), thresholds()) |> network_config(config)
      },
      Map.merge(
        Map.delete(Stores.postgres(), :clock),
        %{
          clock: Infrastructure.SystemClock,
          areas: Infrastructure.ConfigAreaRegistry,
          # read again under the lock of the area by who writes into it (FM76)
          area_open_now: &AreaOpenNow.run(network_id, &1),
          access: Infrastructure.ConfigAccessControl,
          forbidden: Infrastructure.PatternDetector,
          ids: Infrastructure.PrefixedIds,
          secret_cipher: VaultKeyCipher
        }
      )
      |> Map.merge(Map.new(adapters))
    )
  end

  # the background jobs of this node are off (`TEJENTE_JOBS_INTERVAL=0`)
  defp exports_off? do
    config = Application.get_env(:tejente_knowledge, ExportWorker, [])
    (config[:interval] || 0) <= 0
  end

  # The capabilities that change what an area holds: a key with none of them reads, and no more.
  @content_writes Enum.map(
                    ~w(knowledge.claim.propose knowledge.claim.ingest knowledge.claim.decide
                       knowledge.graph.link knowledge.document.write knowledge.work.write
                       knowledge.skill.write knowledge.entity.write knowledge.pointer.write
                       knowledge.workflow.write),
                    &Permissions.fetch!/1
                  )

  # The layer of the key (ADR-065): it only ever lowers. `full` carries the permissions of its owner, so it
  # caps nothing they could do.
  defp limit(config, {member, %Actor{kind: :agent} = key}) do
    if Enum.any?(@content_writes, &Authorization.allowed?(key, &1)),
      do: config,
      else: %{config | key_ceilings: Map.put(config.key_ceilings, member, :read)}
  end

  defp limit(config, _person), do: config

  # What the network fixes for itself (NS3, ADR-063) replaces the fixed value; without it nothing changes.
  defp network_config(config, %NetworkConfig{} = network) do
    [
      :expiry_warning,
      :pointer_freshness_days,
      :pointer_unanswered_days,
      :pointer_suggestion_threshold
    ]
    |> Enum.reduce(config, fn key, acc ->
      case Map.fetch!(network, key) do
        nil -> acc
        value -> Map.put(acc, key, value)
      end
    end)
  end

  # `Settings` names them without the `_threshold` suffix of the core's configuration.
  defp thresholds do
    :tejente_web
    |> Application.get_env(:thresholds, %{})
    |> Map.new(fn
      {key, value} when key in [:answer, :duplicate, :update] -> {:"#{key}_threshold", value}
      {:same_question, value} -> {:same_question_similarity, value}
      {key, value} -> {key, value}
    end)
  end
end
