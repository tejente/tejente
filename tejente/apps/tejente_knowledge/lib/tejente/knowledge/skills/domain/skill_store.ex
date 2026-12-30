defmodule Tejente.Knowledge.Skills.Domain.SkillStore do
  @moduledoc "Skills and their versions (ADR-058). Reads with a `Tx` lock the rows (ADR-017)."
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type skill :: Tejente.Knowledge.Skills.Domain.Skill.t()
  @type version :: Tejente.Knowledge.Skills.Domain.SkillVersion.t()
  @typedoc "An agent whose person said no to the network skill (SS18)."
  @type refusal :: %{
          skill_id: String.t(),
          actor: String.t(),
          key_id: String.t(),
          core: integer(),
          at: DateTime.t()
        }
  @type install :: Tejente.Knowledge.Skills.Domain.SkillInstall.t()

  @doc "The skill, or nil."
  @callback get(Tx.reader(), id :: String.t()) :: skill() | nil

  @doc "The skills of `ids`, unknown ids skipped, in no order (one read, for lists)."
  @callback get_many(Tx.reader(), ids :: [String.t()]) :: [skill()]

  @doc "The skill of `area` called `name`, or nil."
  @callback find(Tx.reader(), area :: String.t(), name :: String.t()) :: skill() | nil

  @doc "Skills of the given areas (`nil` = every area), in creation order."
  @callback list(Tx.reader(), %{optional(:areas) => [String.t()] | nil}) :: [skill()]

  @doc "The system skill of the network (SS1), or nil."
  @callback system(Tx.reader()) :: skill() | nil

  @doc """
  Stores or replaces the skill. A network keeps one system skill (SS2): a second one raises a `DomainError`
  `:system_skill_exists`.
  """
  @callback save(Tx.t(), skill()) :: :ok

  @doc "The version, or nil."
  @callback get_version(Tx.reader(), id :: String.t()) :: version() | nil

  @doc "Every version of the skill, in publication order."
  @callback versions(Tx.reader(), skill_id :: String.t()) :: [version()]

  @doc "Every version of any of the skills, in publication order (one read, for lists)."
  @callback versions_of(Tx.reader(), skill_ids :: [String.t()]) :: [version()]

  @doc "Versions of the given areas (`nil` = every area) and states (`nil` = every state), in publication order."
  @callback list_versions(Tx.reader(), %{
              optional(:areas) => [String.t()] | nil,
              optional(:states) => [atom()] | nil
            }) :: [version()]

  @doc "Stores or replaces the version."
  @callback save_version(Tx.t(), version()) :: :ok

  @doc "What one agent (member and key) carries of the skill, or nil."
  @callback get_install(
              Tx.reader(),
              skill_id :: String.t(),
              actor :: String.t(),
              key_id :: String.t()
            ) :: install() | nil

  @doc "What every agent carries of the skill, in creation order."
  @callback installs(Tx.reader(), skill_id :: String.t()) :: [install()]

  @doc "What every agent carries of any of the skills, in creation order (one read, for lists)."
  @callback installs_for(Tx.reader(), skill_ids :: [String.t()]) :: [install()]

  @doc "What one agent (member and key) carries, of every skill, in creation order."
  @callback installs_of(Tx.reader(), actor :: String.t(), key_id :: String.t()) :: [install()]

  @doc "Stores or replaces what an agent carries (one record per skill and agent)."
  @callback save_install(Tx.t(), install()) :: :ok

  @doc "That the person of one agent (member and key) said no to the skill, or nil."
  @callback get_refusal(
              Tx.reader(),
              skill_id :: String.t(),
              actor :: String.t(),
              key_id :: String.t()
            ) :: refusal() | nil

  @doc "Stores or replaces the refusal (one per skill and agent)."
  @callback save_refusal(Tx.t(), refusal()) :: :ok

  @doc "Removes the refusal of one agent, if any (SS20)."
  @callback delete_refusal(
              Tx.t(),
              skill_id :: String.t(),
              actor :: String.t(),
              key_id :: String.t()
            ) :: :ok
end
