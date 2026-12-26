defmodule TejenteWeb.Boot do
  @moduledoc """
  What the node checks before it serves (MC6, ADR-019): vectors of two embedding models are never
  compared, so it refuses to start when the index holds vectors of another model than the
  embedder's. The check is across networks (one embedding model per instance).
  """
  alias Tejente.Accounts.Users.Application.{GrantRoleByEmail, RegisterUser}
  alias Tejente.Knowledge.Search.Application.CheckEmbeddingModel
  alias Tejente.Knowledge.Shared.Application.PurgeNetwork
  alias Tejente.Knowledge.Shared.Domain.{NetworkConfig, Scope}
  alias Tejente.Knowledge.Shared.Infrastructure.NetworkStatusSubscriber
  alias Tejente.Networks.Networks.Application.ListNetworks
  alias TejenteWeb.{Composition, Uuid}

  require Logger
  alias Tejente.Shared.Actor

  @doc "`:ok`, or raises naming both models, or both sizes of the vectors (EM3)."
  @spec check_embedding_model!() :: :ok
  def check_embedding_model! do
    d = Composition.deps("_instance", %NetworkConfig{})

    size = Application.fetch_env!(:tejente_knowledge, :embedding_dimensions)

    case CheckEmbeddingModel.run(%{d | scope: Scope.new("_instance")}, size) do
      :ok -> :ok
      {:error, error} -> raise error.message
    end
  end

  @doc """
  Seeds the network status projection at every start (ADR-031, TN5): the scheduler lists the
  active networks through it, so a network without a row is invisible to every periodic
  process. New networks get their row from `NetworkCreated`; this covers the ones created
  before the subscriber existed, and it is idempotent. A `:deleted` network stays deleted.
  """
  @spec ensure_network_status!() :: :ok
  def ensure_network_status! do
    case ListNetworks.run(%{
           actor: Actor.system()
         }) do
      {:ok, networks} ->
        Enum.each(networks, &seed_status/1)
        Logger.info("network status projection seeded for #{length(networks)} network(s)")

      {:error, reason} ->
        # Never stops the node: without the seed the periodic processes see no network.
        Logger.warning("network status projection not seeded: #{inspect(reason)}")
    end

    :ok
  end

  @doc """
  Gives every active network its skill, made of the core of this release (SS7–SS9, ADR-084). Idempotent,
  run at every start once the endpoint is up. Never stops the node: what fails is logged.
  """
  @spec ensure_system_skills!((String.t() -> term())) :: :ok
  def ensure_system_skills!(ensure \\ &TejenteWeb.NetworkSkill.ensure/1) do
    case ListNetworks.run(%{actor: Actor.system()}) do
      {:ok, networks} ->
        for %{status: :active, id: id} <- networks, do: ensure_one(ensure, id)

      {:error, reason} ->
        Logger.warning("network skills not ensured: #{inspect(reason)}")
    end

    :ok
  end

  defp ensure_one(ensure, id) do
    ensure.(id)
  rescue
    exception ->
      Logger.warning("network skill of #{id} not ensured: #{Exception.message(exception)}")
  end

  # `RecordNetworkStatus` treats a missing row as `:active` and skips the write, which is right
  # for events and wrong for a seed: here we upsert, keeping a deleted network deleted.
  defp seed_status(network) do
    deps = NetworkStatusSubscriber.deps(network.id)

    case deps.network_status.status(deps.scope) do
      :deleted -> :ok
      _status -> deps.network_status.record(deps.scope, network.status)
    end
  end

  @doc """
  Removes what is left of the deleted networks (TN13): the rows of a write that crossed the delete before
  the writes were refused, or in a server of the release before this one. Only of a network that is
  deleted both for `networks` and here. A failure is said and never stops the node: the next start tries again.
  """
  @spec purge_deleted_networks() :: :ok
  def purge_deleted_networks do
    case ListNetworks.run(%{actor: Actor.system()}) do
      {:ok, networks} ->
        for %{status: :deleted, id: id} <- networks, do: purge_deleted(id)
        :ok

      {:error, reason} ->
        Logger.warning("deleted networks not looked at: #{inspect(reason)}")
    end
  end

  defp purge_deleted(id) do
    deps = NetworkStatusSubscriber.deps(id)

    if deps.network_status.status(deps.scope) == :deleted and
         deps.network_data.any?(deps.scope) do
      :ok = PurgeNetwork.run(deps)
      Logger.info("removed what was left of the deleted network #{id}")
    end
  rescue
    exception ->
      Logger.warning("deleted network #{id} not purged: #{Exception.message(exception)}")
  end

  @doc """
  The first instance admin, from the environment (`config :tejente_web, :instance_admin,
  email:, password:`, set by `TEJENTE_ADMIN_EMAIL` and `TEJENTE_ADMIN_PASSWORD`). Idempotent, run at every start:
  the account is created if it does not exist and given the `instance_admin` role. An account that already
  exists keeps its password (the variable never resets it). Without the setting it does nothing; a password
  the account rules refuse stops the start, so a bad setting is seen at once. Never logs the password. When the account is a member of
  a network the start goes on without the role and the log says what to do (AUTH21).
  """
  @spec ensure_instance_admin!() :: :ok
  def ensure_instance_admin! do
    case Application.get_env(:tejente_web, :instance_admin) do
      nil ->
        :ok

      settings ->
        ensure_admin!(Keyword.fetch!(settings, :email), Keyword.fetch!(settings, :password))
    end
  end

  defp ensure_admin!(email, password) do
    case RegisterUser.run(%{id: Uuid.generate(), email: email, password: password}) do
      :ok ->
        Logger.info("instance admin account created")

      {:error, {:email_taken, _}} ->
        :ok

      {:error, {:invalid, _, :password_length}} ->
        raise "TEJENTE_ADMIN_EMAIL / TEJENTE_ADMIN_PASSWORD refused: the password needs 12 to 72 characters " <>
                "(accented letters and symbols count as more than one)"

      {:error, reason} ->
        raise "TEJENTE_ADMIN_EMAIL / TEJENTE_ADMIN_PASSWORD refused: #{inspect(reason)}"
    end

    case GrantRoleByEmail.run(%{
           actor: Actor.system(),
           email: email,
           role: "instance_admin"
         }) do
      :ok ->
        :ok

      # AUTH21: a wrong address must not take the installation down
      {:error, {:account_in_network, _}} ->
        Logger.warning(
          "TEJENTE_ADMIN_EMAIL (#{email}) is the address of a member of a network, so it was not " <>
            "made the instance admin: an instance account is never a member of a network. Set " <>
            "TEJENTE_ADMIN_EMAIL to a different address, or remove the account from its networks " <>
            "(suspended ones included), and start again."
        )

      {:error, reason} ->
        raise "could not make #{email} the instance admin: #{inspect(reason)}"
    end
  end
end
