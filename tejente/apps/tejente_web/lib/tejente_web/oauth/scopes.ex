defmodule TejenteWeb.OAuth.Scopes do
  @moduledoc """
  The scopes Boruta knows (spike, request 12): `read`, `write`, `decide`, `admin` and one `net:<slug>` per
  pilot network. Boruta only issues scopes that exist, and treats them as public: who may be granted
  `admin` is decided by the consent page, which calls Boruta only with what the person ticked.
  """
  alias TejenteWeb.OAuth.Pilot

  @doc "Makes sure every scope in `names` exists. Idempotent."
  @spec ensure!([String.t()]) :: :ok
  def ensure!(names) do
    for name <- Enum.uniq(names), do: ensure_one(name)
    :ok
  end

  @doc "The scopes of the whole pilot."
  def ensure_pilot! do
    # with `:all` the `net:<slug>` of a network is made when somebody authorizes it
    nets = if is_list(Pilot.enabled_networks()), do: Pilot.enabled_networks(), else: []
    ensure!(Pilot.scopes() ++ Enum.map(nets, &Pilot.net_scope/1))
  end

  defp ensure_one(name) do
    case Boruta.Ecto.Admin.create_scope(%{name: name, public: true}) do
      {:ok, _scope} -> :ok
      # the name is unique: it was already there
      {:error, _changeset} -> :ok
    end
  end
end
