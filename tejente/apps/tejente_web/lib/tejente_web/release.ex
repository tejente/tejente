defmodule TejenteWeb.Release do
  @moduledoc """
  Operator commands for a running release (no Mix), run against the live node:

      bin/tejente rpc 'TejenteWeb.Release.make_instance_admin("you@example.com")'

  `make_instance_admin/1` gives an existing account (one that accepted an invitation, or the one
  created from `TEJENTE_ADMIN_EMAIL`) the role that creates and manages
  networks. The instance admin belongs to no network and reads no claims (ADR-032).

      bin/tejente rpc 'TejenteWeb.Release.migrate_pointers("muse", dry_run: true)'

  `migrate_pointers/2` moves the old pointer claims of a network to the pointers of ADR-061, one step per run
  (PT28). `mix tejente.migrate_pointers` is the same outside a release.
  """
  alias Tejente.Accounts.Users.Application.GrantRoleByEmail
  alias Tejente.Knowledge.Claims.Application.MigrateLegacyPointers
  alias TejenteWeb.Composition

  @spec make_instance_admin(String.t()) :: :ok | {:error, String.t()}
  def make_instance_admin(email) when is_binary(email) do
    case GrantRoleByEmail.run(%{
           actor: Tejente.Shared.Actor.system(),
           email: email,
           role: "instance_admin"
         }) do
      :ok ->
        :ok

      {:error, {:not_found, _, _}} ->
        {:error,
         "No account with that e-mail: accounts come from invitations or from TEJENTE_ADMIN_EMAIL."}

      {:error, _other} ->
        {:error, "Could not grant the role."}
    end
  end

  @spec migrate_pointers(String.t(), keyword()) :: :ok | {:error, String.t()}
  def migrate_pointers(network_id, opts \\ []) when is_binary(network_id) do
    with {:ok, config, _status} <- Composition.load_config(network_id),
         deps = Composition.deps(network_id, config, caller: %{actor: "system"}),
         {:ok, report} <- MigrateLegacyPointers.run(deps, Map.new(opts)) do
      IO.puts(format_migration(report))
    else
      {:error, %{message: message}} -> {:error, message}
      {:error, reason} -> {:error, "Network #{network_id} cannot be served: #{inspect(reason)}"}
    end
  end

  @doc false
  def format_migration(%{claims: []}), do: "No active claim of type pointer: nothing to migrate."

  def format_migration(%{dry_run: dry_run, claims: claims}) do
    head = if dry_run, do: "Dry run: nothing was written.\n", else: ""

    lines =
      Enum.map_join(claims, "\n", fn c ->
        ids =
          for key <- [:pointer_id, :fact_id], id = c[key], into: "", do: " #{key}=#{id}"

        detail = if c[:detail], do: " (#{c.detail})", else: ""

        "#{c.claim_id} [#{c.area}] #{c.status} actions=#{Enum.join(c.actions, ",")}#{ids}#{detail}"
      end)

    head <>
      lines <>
      "\nThe owner of each area approves what was proposed with decide; then run it again."
  end
end
