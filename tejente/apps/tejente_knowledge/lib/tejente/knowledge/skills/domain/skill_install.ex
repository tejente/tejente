defmodule Tejente.Knowledge.Skills.Domain.SkillInstall do
  @moduledoc """
  What one agent carries of a skill (SK14). Pure.

  An agent is the member that acts **plus the key** it acts through (`actor` and `key_id`, the plan's section
  5): two agents of one person are two records, and revoking a key leaves its trace. `version` is what the
  agent declared installed (`report`) with the channel it follows; a **trial** (a version downloaded to
  review it) is kept apart and never becomes the installed one, so it is neither an installation nor a
  delay. `delivered_*` is the last package `install` handed out, which says nothing about being installed.

  `history` entries are `%{at, kind, detail}` with kind `delivered`, `installed` or `trial_reported`.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Skills.Domain.{AgentProfile, SkillVersion}

  @enforce_keys [:id, :skill_id, :area, :actor, :key_id, :key_name, :created_at]
  defstruct [
    :id,
    :skill_id,
    :area,
    :actor,
    :key_id,
    :key_name,
    :created_at,
    :version,
    :version_id,
    :sha256,
    :reported_at,
    :trial_version,
    :trial_version_id,
    :trial_at,
    :delivered_version,
    :delivered_at,
    channel: :stable,
    profile: %AgentProfile{},
    history: []
  ]

  @type t :: %__MODULE__{}

  @doc "An empty record of an agent for a skill. `attrs`: `id`, `skill_id`, `area`, `actor`, `key_id`, `key_name`, `at`."
  @spec new(map()) :: t()
  def new(attrs) do
    %__MODULE__{
      id: attrs.id,
      skill_id: attrs.skill_id,
      area: attrs.area,
      actor: attrs.actor,
      key_id: attrs.key_id,
      key_name: attrs.key_name,
      created_at: attrs.at
    }
  end

  @doc "Whether two records are the same agent: the same member through the same key."
  @spec same_agent?(t(), t()) :: boolean()
  def same_agent?(%__MODULE__{} = a, %__MODULE__{} = b),
    do: a.actor == b.actor and a.key_id == b.key_id

  @doc """
  The agent says what it is and what it has (SK28), so the library can tell which versions suit it. The last
  declaration stands; declaring nothing changes nothing.
  """
  @spec declare(t(), AgentProfile.t() | nil) :: t()
  def declare(%__MODULE__{} = i, nil), do: i
  def declare(%__MODULE__{} = i, %AgentProfile{} = profile), do: %{i | profile: profile}

  @doc "What the agent declared; a record with none (a stored `nil`) is an agent that has nothing."
  @spec profile_of(t()) :: AgentProfile.t()
  def profile_of(%__MODULE__{profile: %AgentProfile{} = profile}), do: profile
  def profile_of(%__MODULE__{}), do: %AgentProfile{}

  @doc "Whether the agent declared an installed version (a trial does not count)."
  @spec official?(t()) :: boolean()
  def official?(%__MODULE__{version: version}), do: version != nil

  @doc "Notes the package `install` handed to the agent."
  @spec deliver(t(), SkillVersion.t(), :stable | :beta, DateTime.t()) :: t()
  def deliver(%__MODULE__{} = i, %SkillVersion{} = v, channel, at) do
    %{
      i
      | delivered_version: v.version,
        delivered_at: at,
        history: i.history ++ [entry(at, :delivered, %{version: v.version, channel: channel})]
    }
  end

  @doc """
  The agent declares it carries `version`, following `channel`. Only an approved or retired version can be
  installed (a retired one is still a fact the agent must be told about). Returns whether anything changed:
  repeating the same report adds nothing to the history.
  """
  @spec report(t(), SkillVersion.t(), :stable | :beta, DateTime.t()) ::
          {:ok, t(), boolean()} | {:error, DomainError.t()}
  def report(%__MODULE__{} = i, %SkillVersion{state: state} = v, channel, at)
      when state in [:approved, :retired] do
    cond do
      channel not in SkillVersion.channels() ->
        {:error, DomainError.new(:invalid_input, "channel is stable or beta")}

      i.version_id == v.id and i.channel == channel ->
        {:ok, i, false}

      true ->
        {:ok,
         %{
           i
           | version: v.version,
             version_id: v.id,
             sha256: v.package.sha256,
             channel: channel,
             reported_at: at,
             history:
               i.history ++ [entry(at, :installed, %{version: v.version, channel: channel})]
         }, true}
    end
  end

  def report(%__MODULE__{}, %SkillVersion{} = v, _channel, _at) do
    {:error,
     DomainError.new(
       :not_installable,
       "Version #{v.version} is #{v.state}: only an approved version is installed. " <>
         "To say you downloaded it to review it, report it with trial: true"
     )}
  end

  @doc "The agent declares a version it downloaded to review: kept apart, never installed or late."
  @spec report_trial(t(), SkillVersion.t(), DateTime.t()) :: t()
  def report_trial(%__MODULE__{} = i, %SkillVersion{} = v, at) do
    %{
      i
      | trial_version: v.version,
        trial_version_id: v.id,
        trial_at: at,
        history: i.history ++ [entry(at, :trial_reported, %{version: v.version})]
    }
  end

  defp entry(at, kind, detail), do: %{at: at, kind: kind, detail: detail}
end
