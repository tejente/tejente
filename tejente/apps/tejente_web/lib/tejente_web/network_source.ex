defmodule TejenteWeb.NetworkSource do
  @moduledoc """
  What the export of a whole network takes from outside `knowledge` (NX3): the rows of `networks`, with the
  e-mail of the account of each member, which is `accounts`'. The contexts never call each other: they are
  composed here.
  """
  @behaviour Tejente.Knowledge.Exports.Domain.NetworkSource

  alias Tejente.Accounts.Users.Application.FindEmails
  alias Tejente.Networks.Networks.Application.ReadPackageRows
  alias Tejente.Shared.Actor
  alias TejenteWeb.BuildInfo

  @members "networks.memberships"

  @impl true
  def version, do: BuildInfo.version()

  @impl true
  def read(network) do
    with {:ok, %{collections: collections, accounts: accounts} = read} <-
           ReadPackageRows.run(%{actor: Actor.system(), network: network}),
         {:ok, emails} <-
           FindEmails.run(%{actor: Actor.system(), user_ids: Map.values(accounts)}) do
      {:ok,
       Enum.map(collections, fn
         {@members, lines} ->
           waiting = Map.get(read, :awaiting_emails, %{})
           {@members, Enum.map(lines, &with_email(&1, accounts, emails, waiting))}

         other ->
           other
       end)}
    end
  end

  # a member with no account (a reserved or system actor) has none; who waits since an import, the one they had
  defp with_email(line, accounts, emails, waiting),
    do:
      Map.put(
        line,
        "email",
        emails[accounts[line["actor_id"]]] || waiting[line["actor_id"]]
      )
end
