defmodule TejenteWeb.DocumentNotifier do
  @moduledoc """
  The notifier of the core (ADR-026, ADR-043): every digest goes to the webhook or the log as
  always, and, when the network turns `email_document_notices` on, whoever a document was shared
  with gets an e-mail. A role means its members. Access is checked again here, at delivery.
  A failed e-mail leaves the digest pending, so both may repeat (at least once).
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.Notifier

  alias Tejente.Knowledge.Documents.Application.DescribeDocument
  alias Tejente.Knowledge.Shared.Infrastructure.WebhookNotifier
  alias Tejente.Networks.Memberships.Application.ListDirectory
  alias Tejente.Networks.Networks.Application.LoadNetworkConfig
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Composition, Directory, Mail}
  alias TejenteWeb.Mail.DocumentMail

  @mailed ~w(DocumentDeposited DocumentShared)

  @impl true
  def deliver(scope, recipient, notice) do
    with :ok <- WebhookNotifier.deliver(scope, recipient, notice) do
      case Enum.filter(notice.items, &(&1.event.type in @mailed)) do
        [] -> :ok
        items -> mail(scope.network_id, recipient, items)
      end
    end
  end

  defp mail(network, recipient, items) do
    {:ok, directory} = ListDirectory.run(%{actor: Actor.system(), network: network})

    if directory.email_document_notices and Mail.enabled_for?(network) do
      members = Enum.filter(directory.members, &named?(&1, recipient))
      send_all(network, directory.members, members, items)
    else
      :ok
    end
  end

  defp named?(member, "role:" <> _ = role), do: role in member.roles
  defp named?(member, actor_id), do: member.actor_id == actor_id

  defp send_all(network, everyone, members, items) do
    emails = Directory.emails(members)
    deps = Composition.scheduled_deps(network)

    results =
      for member <- members, item <- items, email = emails[member.user_id] do
        send_one(deps, network, everyone, member, email, item)
      end

    if Enum.any?(results, &(&1 == {:error, :mail_failed})),
      do: {:error, :mail_failed},
      else: :ok
  end

  defp send_one(deps, network, everyone, member, email, %{event: event}) do
    "document:" <> id = event.stream

    case DescribeDocument.run(deps, member.actor_id, %{document_id: id}) do
      {:ok, document} ->
        Mail.deliver_for(
          network,
          DocumentMail.build(%{
            email: email,
            network_name: network_name(network),
            title: document.title,
            area: document.area,
            by: name_of(everyone, event.actor),
            link: link(network, id),
            locale: Mail.recipient_locale(email)
          })
        )

      # no longer theirs to see
      _ ->
        :ok
    end
  end

  defp name_of(members, actor_id),
    do: Enum.find_value(members, actor_id, &(&1.actor_id == actor_id && &1.name))

  defp network_name(network) do
    case LoadNetworkConfig.run(network) do
      {:ok, %{name: name}} -> name
      _ -> network
    end
  end

  defp link(network, id) do
    base =
      if Mail.public_url() == "", do: TejenteWeb.Endpoint.url(), else: Mail.public_url()

    base <> "/n/#{network}/documents/#{id}"
  end
end
