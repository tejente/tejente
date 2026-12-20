defmodule Tejente.Knowledge.Skills.Domain.SkillVersion do
  @moduledoc """
  One version of a skill (SK2–SK7): a semantic version, change notes, the package kept in custody (its
  document and sha256), a state and a history. Pure.

  States: `pending` → `approved` or `rejected`; an `approved` one may later be `retired` by the owner (SK16).
  Publishing never activates: only the owner of the area approves, choosing its `channel` (`stable`, for the
  whole company, or `beta`, only for who asks for it), and a rejection or a retirement needs a reason. A new version must be greater than every one ever published
  of the skill, rejected ones included, so a number always means one package.

  `deadline` (SK27) is the day by which the agents of a `required` skill should carry the version, set by the
  owner when approving; it only points and warns, it never blocks. `compatibility` (SK28) is `%{agents,
  requires}`: the kinds of agent the version is for (empty = every agent) and what an agent must have.

  `package` is `%{document_id, document_version, name, media_type, size, sha256}`, or `%{text, name,
  media_type, size, sha256, core, house_rules}` for a version of the system skill, which keeps its text in itself (SS1). `history` entries are
  `%{at, by, kind, detail, reason}` with kind `published`, `approved`, `rejected`, `retired` or
  `downloaded_for_review`.
  """
  alias Tejente.Knowledge.Shared.Domain.{DomainError, TargetKind}
  alias Tejente.Knowledge.Skills.Domain.{AgentProfile, Skill}

  @enforce_keys [:id, :skill_id, :area, :version, :package, :publisher, :published_at]
  defstruct [
    :id,
    :skill_id,
    :area,
    :version,
    :notes,
    :package,
    :publisher,
    :published_at,
    :decided_by,
    :decided_at,
    :reason,
    :retired_by,
    :retired_at,
    :deadline,
    compatibility: %{agents: [], requires: []},
    channel: :stable,
    state: :pending,
    history: []
  ]

  @type t :: %__MODULE__{}

  @format ~r/^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$/
  @states [:pending, :approved, :rejected, :retired]
  @channels [:stable, :beta]

  def states, do: @states
  def channels, do: @channels

  @doc "A new version, `pending`, with its first history entry. `attrs`: `id`, `skill_id`, `area`, `version`, `notes`, `package`, `by`, `at`."
  @spec publish(map()) :: {:ok, t()} | {:error, DomainError.t()}
  def publish(attrs) do
    with {:ok, _parsed} <- parse(attrs[:version]),
         {:ok, compatibility} <- compatibility(attrs[:compatibility]) do
      {:ok,
       %__MODULE__{
         id: attrs.id,
         skill_id: attrs.skill_id,
         area: attrs.area,
         version: attrs.version,
         notes: attrs[:notes],
         package: attrs.package,
         publisher: attrs.by,
         published_at: attrs.at,
         compatibility: compatibility,
         history: [entry(attrs.at, attrs.by, :published, %{version: attrs.version}, nil)]
       }}
    end
  end

  @doc """
  A version of the system skill (SS1, ADR-083): born `approved` on `stable`, with its `text` kept in the
  version itself. `attrs`: `id`, `skill_id`, `version`, `notes`, `text`, `by`, `at`, and `core` and
  `house_rules`, what the text was made of (ADR-084), and `rules_change` when an admin changed them (ADR-085).
  """
  @spec system_version(map()) :: {:ok, t()} | {:error, DomainError.t()}
  def system_version(%{text: text} = attrs) do
    package = %{
      text: text,
      name: "SKILL.md",
      media_type: "text/markdown",
      size: byte_size(text),
      sha256: TargetKind.fingerprint(text)
    }

    package = Map.merge(package, Map.take(attrs, [:core, :house_rules, :rules_change]))

    with {:ok, version} <-
           publish(Map.merge(attrs, %{area: Skill.network_area(), package: package})) do
      approve(version, attrs.by, attrs.at)
    end
  end

  @doc "Parses a semantic version `MAJOR.MINOR.PATCH` (a prerelease is allowed, build metadata is not)."
  @spec parse(term()) :: {:ok, Version.t()} | {:error, DomainError.t()}
  def parse(version) when is_binary(version) do
    with true <- Regex.match?(@format, version),
         {:ok, parsed} <- Version.parse(version) do
      {:ok, parsed}
    else
      _ -> invalid(version)
    end
  end

  def parse(other), do: invalid(other)

  defp invalid(value) do
    {:error,
     DomainError.new(
       :invalid_version,
       "version #{inspect(value)} is not a semantic version: send MAJOR.MINOR.PATCH, e.g. 1.2.0"
     )}
  end

  @doc "`:ok` when `version` is greater than every version in `existing` (any state); an error naming the greatest otherwise."
  @spec check_newer(String.t(), [t()]) :: :ok | {:error, DomainError.t()}
  def check_newer(version, existing) do
    with {:ok, candidate} <- parse(version) do
      compare_with_greatest(candidate, version, greatest(existing))
    end
  end

  defp compare_with_greatest(_candidate, _version, nil), do: :ok

  defp compare_with_greatest(candidate, version, top) do
    {:ok, current} = parse(top.version)

    if Version.compare(candidate, current) == :gt do
      :ok
    else
      {:error,
       DomainError.new(
         :version_not_greater,
         "Version #{version} is not greater than #{top.version}, the latest published: send a higher one"
       )}
    end
  end

  @doc "The version with the greatest semantic version, whatever its state."
  @spec greatest([t()]) :: t() | nil
  def greatest([]), do: nil

  def greatest(versions),
    do: Enum.max_by(versions, &elem(parse(&1.version), 1), Version, fn -> nil end)

  @doc """
  The greatest `approved` version a channel offers (SK13): `stable` only the stable ones, `beta` the greatest
  of both. A pending, rejected or retired version is never offered.
  """
  @spec latest_approved([t()], :stable | :beta, AgentProfile.t() | nil) :: t() | nil
  def latest_approved(versions, channel \\ :stable, profile \\ nil) do
    versions
    |> Enum.filter(
      &(&1.state == :approved and (channel == :beta or &1.channel == :stable) and
          (profile == nil or compatible?(&1, profile)))
    )
    |> greatest()
  end

  @doc """
  Approves a pending version on a channel (`stable` unless the owner says `beta`), optionally with the
  `deadline` (a `Date`, already checked by `deadline/3`) the owner sets for a required skill.
  """
  @spec approve(t(), String.t(), DateTime.t(), :stable | :beta, Date.t() | nil) ::
          {:ok, t()} | {:error, DomainError.t()}
  def approve(v, by, at, channel \\ :stable, deadline \\ nil)

  def approve(%__MODULE__{state: :pending} = v, by, at, channel, deadline)
      when channel in @channels do
    detail = Map.reject(%{channel: channel, deadline: deadline}, fn {_k, x} -> is_nil(x) end)

    {:ok,
     %{
       v
       | state: :approved,
         channel: channel,
         deadline: deadline,
         decided_by: by,
         decided_at: at,
         history: v.history ++ [entry(at, by, :approved, detail, nil)]
     }}
  end

  def approve(%__MODULE__{state: :pending}, _by, _at, _channel, _deadline),
    do: {:error, DomainError.new(:invalid_input, "channel is stable or beta")}

  def approve(%__MODULE__{} = v, _by, _at, _channel, _deadline), do: not_pending(v)

  @doc """
  The deadline the owner gave when approving (SK27), checked: an ISO date (`YYYY-MM-DD`) that is not in the past,
  and only for a `required` skill. `nil` is no deadline.
  """
  @spec deadline(term(), atom(), Date.t()) :: {:ok, Date.t() | nil} | {:error, DomainError.t()}
  def deadline(nil, _level, _today), do: {:ok, nil}

  def deadline(given, level, today) do
    with :ok <- required_level(level),
         {:ok, date} <- parse_date(given),
         :ok <- not_past(date, today) do
      {:ok, date}
    end
  end

  defp required_level(:required), do: :ok

  defp required_level(level) do
    {:error,
     DomainError.new(
       :deadline_not_allowed,
       "A deadline only makes sense for a required skill, and this one is #{level}: set level required or leave the deadline out"
     )}
  end

  defp parse_date(given) when is_binary(given) do
    case Date.from_iso8601(given) do
      {:ok, date} -> {:ok, date}
      _ -> invalid_deadline()
    end
  end

  defp parse_date(%Date{} = date), do: {:ok, date}
  defp parse_date(_other), do: invalid_deadline()

  defp invalid_deadline,
    do:
      {:error,
       DomainError.new(:invalid_deadline, "deadline is a day, as YYYY-MM-DD, today or later")}

  defp not_past(date, today),
    do: if(Date.compare(date, today) == :lt, do: invalid_deadline(), else: :ok)

  @doc "Whether the deadline of the version has passed on `today` (the day after it)."
  @spec overdue?(t(), Date.t()) :: boolean()
  def overdue?(%__MODULE__{deadline: nil}, _today), do: false
  def overdue?(%__MODULE__{deadline: deadline}, today), do: Date.compare(today, deadline) == :gt

  @doc """
  What a version declares about who it is for (SK28): `agents` (kinds of agent; empty = every agent) and
  `requires` (what an agent must have), checked and normalized.
  """
  @spec compatibility(term()) :: {:ok, map()} | {:error, DomainError.t()}
  def compatibility(nil), do: {:ok, %{agents: [], requires: []}}

  def compatibility(%{} = given) do
    agents = Map.get(given, :agents, [])
    requires = Map.get(given, :requires, [])

    if AgentProfile.token_list?(agents) and AgentProfile.token_list?(requires) do
      {:ok, %{agents: Enum.uniq(agents), requires: Enum.uniq(requires)}}
    else
      {:error,
       DomainError.new(
         :invalid_input,
         "compatibility is an object with agents (kinds of agent) and requires (what the agent must have), both lists of short names"
       )}
    end
  end

  def compatibility(_other),
    do:
      {:error,
       DomainError.new(:invalid_input, "compatibility is an object with agents and requires")}

  @doc "Whether the agent described by `profile` can take this version (SK28)."
  @spec compatible?(t(), AgentProfile.t()) :: boolean()
  def compatible?(%__MODULE__{} = v, %AgentProfile{} = profile),
    do: incompatibility(v, profile) == nil

  @doc "Why the agent cannot take this version, or `nil` when it can."
  @spec incompatibility(t(), AgentProfile.t()) :: String.t() | nil
  def incompatibility(%__MODULE__{compatibility: c}, %AgentProfile{} = profile) do
    missing = c.requires -- profile.has

    cond do
      c.agents != [] and profile.kind not in c.agents ->
        "Version is for agents of kind #{Enum.join(c.agents, ", ")}"

      missing != [] ->
        "Version needs #{Enum.join(missing, ", ")}, which the agent does not have"

      true ->
        nil
    end
  end

  @doc "Retires an approved version (SK16): it is no longer offered; its history stays. A reason is required."
  @spec retire(t(), String.t(), DateTime.t(), String.t() | nil) ::
          {:ok, t()} | {:error, DomainError.t()}
  def retire(%__MODULE__{state: :approved} = v, by, at, reason) do
    if blank?(reason) do
      {:error, DomainError.new(:reason_required, ~s("retire" requires a reason))}
    else
      reason = String.trim(reason)

      {:ok,
       %{
         v
         | state: :retired,
           retired_by: by,
           retired_at: at,
           reason: reason,
           history: v.history ++ [entry(at, by, :retired, %{}, reason)]
       }}
    end
  end

  def retire(%__MODULE__{} = v, _by, _at, _reason) do
    {:error,
     DomainError.new(
       :invalid_transition,
       "Skill version #{v.id} is #{v.state}: only an approved version is retired"
     )}
  end

  @doc "Rejects a pending version; the reason is required."
  @spec reject(t(), String.t(), DateTime.t(), String.t() | nil) ::
          {:ok, t()} | {:error, DomainError.t()}
  def reject(%__MODULE__{state: :pending} = v, by, at, reason) do
    if blank?(reason) do
      {:error, DomainError.new(:reason_required, ~s("reject" requires a reason))}
    else
      reason = String.trim(reason)

      {:ok,
       %{
         v
         | state: :rejected,
           decided_by: by,
           decided_at: at,
           reason: reason,
           history: v.history ++ [entry(at, by, :rejected, %{}, reason)]
       }}
    end
  end

  def reject(%__MODULE__{} = v, _by, _at, _reason), do: not_pending(v)

  @doc "Whether the package may be downloaded to review it: only while it is pending."
  @spec reviewable?(t()) :: boolean()
  def reviewable?(%__MODULE__{state: state}), do: state == :pending

  @doc "Notes a download for review in the history: who, when and with which key."
  @spec downloaded_for_review(t(), String.t(), DateTime.t(), String.t() | nil) :: t()
  def downloaded_for_review(%__MODULE__{} = v, by, at, key) do
    %{v | history: v.history ++ [entry(at, by, :downloaded_for_review, %{key: key}, nil)]}
  end

  defp not_pending(v) do
    {:error,
     DomainError.new(
       :invalid_transition,
       "Skill version #{v.id} is #{v.state}, not pending"
     )}
  end

  defp entry(at, by, kind, detail, reason),
    do: %{at: at, by: by, kind: kind, detail: detail, reason: reason}

  defp blank?(text), do: String.trim(to_string(text || "")) == ""
end
