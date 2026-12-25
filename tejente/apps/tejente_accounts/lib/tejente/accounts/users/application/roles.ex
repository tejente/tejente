defmodule Tejente.Accounts.Users.Application.Roles do
  @moduledoc """
  Role → permission map, owned by the identity context and kept in config:

      config :tejente_accounts, Tejente.Accounts.Authorization,
        roles: %{"admin" => :all, "operator" => ~w(ops.outbox.manage)},
        default_roles: [],
        session_validity_days: 14

  Permissions are declared by every context (`Tejente.Shared.Permissions`, listed in
  `config :tejente_shared, Tejente.Shared.Permissions, sources: [...]`). `default_roles` must stay empty (AUTH21). `validate!/0` runs at boot
  in the composition root, so a role cannot grant a permission nobody declares nor
  an internal one (those are for the system actor only; `:all` still includes them).
  """
  alias Tejente.Shared.Permissions

  # also the `PlatformRoles` port of the legal texts, wired in config (no compile-time dependency)
  @spec roles() :: %{String.t() => :all | [String.t()]}
  def roles, do: Keyword.get(config(), :roles, %{})

  @spec known_role?(String.t()) :: boolean()
  def known_role?(role), do: Map.has_key?(roles(), role)

  @spec default_roles() :: [String.t()]
  def default_roles, do: Keyword.get(config(), :default_roles, [])

  @doc """
  Capabilities every authenticated user holds (ADR-034), configured in the
  composition root. They are a ceiling checked at the delivery edge; the domain
  rules still decide per object.
  """
  @spec implicit_permissions() :: [String.t()]
  def implicit_permissions, do: Keyword.get(config(), :implicit_permissions, [])

  @doc """
  What an admin of a network may put in a custom key of that network with no role that holds it (SS14). Not
  implicit and never in a full key. The owner's roles do not cap it on a custom key: the use case of each
  one checks the membership `admin` flag on every call.
  """
  @spec network_admin_permissions() :: [String.t()]
  def network_admin_permissions, do: Keyword.get(config(), :network_admin_permissions, [])

  @spec session_validity_days() :: pos_integer()
  def session_validity_days, do: Keyword.get(config(), :session_validity_days, 14)

  @doc "Union of the permissions granted by `role_names` (`:all` if any role grants all)."
  @spec permissions_for([String.t()]) :: Tejente.Shared.Actor.permissions()
  def permissions_for(role_names) do
    grants = Enum.map(role_names, &Map.get(roles(), &1, []))

    if :all in grants,
      do: :all,
      else: grants |> List.flatten() |> MapSet.new()
  end

  @doc """
  What a principal may do: the permissions of its roles plus the implicit ones.
  Used for session actors and to cap API keys (`FindActorByApiKey`).
  """
  @spec effective_permissions([String.t()]) :: Tejente.Shared.Actor.permissions()
  def effective_permissions(role_names) do
    case permissions_for(role_names) do
      :all -> :all
      held -> MapSet.union(held, MapSet.new(implicit_permissions()))
    end
  end

  # AK1: what an agent never gets by following its owner: operator tooling, instance administration
  # and account administration. A custom key may still carry some of them one by one.
  @never_full_prefixes ~w(ops. accounts. networks.network.)
  @never_full ~w(networks.membership.invite_first_admin knowledge.ai_cost.read knowledge.ai_cost.manage)

  @doc """
  What a `full` key or connection may do (AK1): the owner's **current** effective permissions (roles plus
  implicit capabilities; every delegable permission for `:all`), minus internal permissions and the
  instance-level ones (`ops.*`, `accounts.*`, `networks.network.*`, `networks.membership.invite_first_admin`, the
  instance AI cost). Resolved at every call, so it shrinks and grows with the owner's roles.
  """
  @spec full_permissions([String.t()]) :: [String.t()]
  def full_permissions(role_names) do
    delegable = delegable_permissions()

    pool =
      case effective_permissions(role_names) do
        :all -> delegable
        held -> Enum.filter(delegable, &(&1 in held))
      end

    Enum.reject(pool, &never_full?/1)
  end

  defp never_full?(permission),
    do:
      permission in @never_full or
        Enum.any?(@never_full_prefixes, &String.starts_with?(permission, &1))

  @doc "Every permission declared by the configured sources."
  @spec known_permissions() :: [String.t()]
  def known_permissions, do: Permissions.configured()

  @doc "Permissions only the system actor uses: no role grants them, no key delegates them."
  @spec internal_permissions() :: [String.t()]
  def internal_permissions, do: Permissions.configured_internal()

  @doc "Permissions an API key may carry."
  @spec delegable_permissions() :: [String.t()]
  def delegable_permissions, do: Permissions.configured_delegable()

  @doc """
  Raises unless every source is compiled in, every role grants only declared, non-internal permissions and
  `default_roles` is empty: an account with a role is a platform one and is never a member of a network
  (AUTH21), so a default role would keep everybody out.
  """
  def validate! do
    if default_roles() != [] do
      raise ArgumentError,
            "default_roles must be empty: an account with a role cannot be a member of a network"
    end

    case Permissions.missing_sources() do
      [] ->
        :ok

      missing ->
        raise ArgumentError, "unknown Tejente.Shared.Permissions sources: #{inspect(missing)}"
    end

    known = known_permissions()
    internal = internal_permissions()

    validate_config!("invalid roles config", roles(), known, internal)

    validate_config!(
      "invalid implicit permissions",
      %{"implicit" => implicit_permissions()},
      known,
      internal
    )
  end

  defp validate_config!(label, config, known, internal) do
    case validate(config, known, internal) do
      :ok -> :ok
      {:error, problems} -> raise ArgumentError, "#{label}: #{inspect(problems)}"
    end
  end

  @spec validate(map(), [String.t()], [String.t()]) :: :ok | {:error, [{String.t(), String.t()}]}
  def validate(roles, known, internal \\ []) do
    problems =
      for {role, permissions} <- roles,
          permissions != :all,
          p <- permissions,
          p not in known or p in internal,
          do: {role, p}

    if problems == [], do: :ok, else: {:error, problems}
  end

  defp config, do: Application.get_env(:tejente_accounts, Tejente.Accounts.Authorization, [])
end
