defmodule Tejente.Knowledge.Shared.Infrastructure.WebhookNotifier do
  @moduledoc """
  Digests to a webhook, or to the log when there is none (AD3, ADR-026). It sends each summary and
  which event it is about, never the event's data: it may hold text the recipient may not see.
  A webhook that answers anything but 2xx fails the delivery, so the notice stays pending and is
  retried. `config :tejente_knowledge, #{inspect(__MODULE__)}, url: "https://…"` (`send:` is for tests).
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.Notifier

  alias Tejente.Knowledge.Shared.Infrastructure.Http
  alias Tejente.Shared.ReadGroup

  require Logger

  @impl true
  def deliver(scope, recipient, notice) do
    ReadGroup.external!("the notifier")

    body = JSON.encode!(digest(scope, recipient, notice))
    config = Application.get_env(:tejente_knowledge, __MODULE__, [])

    case config[:url] do
      nil ->
        Logger.warning("notice #{body}")
        :ok

      url ->
        send = config[:send] || (&post/2)

        case send.(url, body) do
          {:ok, status} when status in 200..299 -> :ok
          {:ok, status} -> {:error, {:webhook_status, status}}
          {:error, reason} -> {:error, reason}
        end
    end
  end

  defp digest(scope, recipient, notice) do
    %{
      network: scope.network_id,
      recipient: recipient,
      subject: notice.subject,
      items:
        for %{summary: summary, event: event} <- notice.items do
          %{summary: summary, event: event.type, stream: event.stream, at: event.at}
        end
    }
  end

  defp post(url, body) do
    case Http.post(url, [], body, timeout: 15_000) do
      {:ok, status, _body} -> {:ok, status}
      {:error, reason} -> {:error, reason}
    end
  end
end
