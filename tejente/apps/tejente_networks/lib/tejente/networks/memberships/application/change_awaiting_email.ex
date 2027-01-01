defmodule Tejente.Networks.Memberships.Application.ChangeAwaitingEmail do
  @moduledoc """
  NI20 (ADR-159): an administrator corrects the e-mail of one who waits, before inviting them. An invitation
  already sent to the old address stops working. Refused: what is not an e-mail (`:invalid_email`) and the one
  of another who waits (`:email_taken`).

  `input`: `actor`, `network`, `actor_id`, `email`.
  """
  alias Tejente.Networks.Memberships.Application.{Awaiting, Invitations}
  alias Tejente.Networks.Shared.Domain.Identity

  @spec run(map(), map()) :: :ok | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, caller} <- Invitations.admin_of(input, deps) do
      deps.transaction.run(fn -> change(deps, network.id.value, caller.actor_id, input) end)
    end
  end

  defp change(deps, net, by, input) do
    email = input[:email] |> to_string() |> String.trim()
    :ok = Awaiting.lock(deps, net)

    with {:ok, member} <- Awaiting.find(deps, net, input[:actor_id]),
         true <- Identity.email?(email) || {:error, :invalid_email},
         :ok <- not_of_another(deps, net, member, email) do
      if Awaiting.same_email?(member.email, email),
        do: :ok,
        else: write(deps, net, by, member, email)
    end
  end

  defp write(deps, net, by, member, email) do
    :ok = Awaiting.revoke(deps, net, member.actor_id, by)
    :ok = deps.memberships.update_awaiting_email(net, member.actor_id, email)
    Invitations.log(deps, net, %{event: "member.awaiting_changed", by: by, on: member.actor_id})
  end

  defp not_of_another(deps, net, member, email) do
    if Enum.any?(
         deps.memberships.awaiting(net),
         &(&1.actor_id != member.actor_id and Awaiting.same_email?(&1.email, email))
       ),
       do: {:error, :email_taken},
       else: :ok
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
