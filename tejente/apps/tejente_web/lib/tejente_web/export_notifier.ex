defmodule TejenteWeb.ExportNotifier do
  @moduledoc """
  Adapter of `ExportNotifier` (NX11): the other administrators of a network are told by mail, when there is
  mail for it, that a whole export was asked for. The mail carries no content and no link. Sent outside the
  request, which it never delays nor fails; nothing of an address or a text is logged.
  """
  @behaviour Tejente.Knowledge.Exports.Domain.ExportNotifier

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Networks.Memberships.Application.ListMembers
  alias Tejente.Networks.Networks.Application.LoadNetworkConfig
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Directory, Mail}
  alias TejenteWeb.Mail.NetworkExportMail

  require Logger

  @impl true
  def requested(%Scope{network_id: network}, %Actor{} = actor, actor_id) do
    {:ok, _} =
      Task.Supervisor.start_child(TejenteWeb.MailTasks, fn ->
        deliver(network, actor, actor_id)
      end)

    :ok
  end

  @doc "Sends the notices, in the calling process."
  @spec deliver(String.t(), Actor.t(), String.t()) :: :ok
  def deliver(network, actor, requester) do
    with true <- Mail.enabled_for?(network),
         {:ok, records} <- ListMembers.run(%{actor: actor, network: network}),
         {:ok, members} <- Directory.members(Actor.system(), network),
         {:ok, %{name: name}} <- LoadNetworkConfig.run(network) do
      admins = for %{admin: true, actor_id: id} <- records, id != requester, do: id
      others = Enum.filter(members, &(&1.actor_id in admins))
      who = Enum.find_value(members, requester, &(&1.actor_id == requester && &1.name))

      for email <- Map.values(Directory.emails(others)),
          do: send_to(network, email, name, who)
    else
      # no mail for this network is the normal case; anything else is said, with no address
      false -> :ok
      error -> Logger.warning("export notice not sent for network #{network}: #{kind(error)}")
    end

    :ok
  rescue
    # an exception may quote the message: only its kind is said
    exception ->
      Logger.warning(
        "export notice not sent for network #{network}: #{inspect(exception.__struct__)}"
      )
  end

  defp kind({:error, %{code: code}}), do: "#{code}"
  defp kind({:error, reason}) when is_atom(reason), do: "#{reason}"
  defp kind({:error, reason}) when is_tuple(reason), do: "#{elem(reason, 0)}"
  defp kind(_), do: "members or settings not read"

  defp send_to(network, email, name, who) do
    message =
      NetworkExportMail.build(%{
        email: email,
        network_name: name,
        requested_by: who,
        locale: Mail.recipient_locale(email)
      })

    with {:error, reason} <- Mail.deliver_for(network, message),
         do: Logger.warning("export notice not sent: #{reason}")
  end
end
