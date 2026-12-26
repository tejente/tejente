defmodule TejenteWeb.Mail.NetworkMail do
  @moduledoc """
  The mail of a network (ML7, ADR-118): a message of a network goes out by its own mail when it has one; if that
  fails, by the one of the instance, and the failure is kept for its administrator. Every send reads the
  configuration of its network and nothing is shared between two, so they never mix.

  Called after the use case committed, never inside a transaction.

  `config :tejente_web, #{inspect(__MODULE__)}, allow_private:` (`TEJENTE_MAIL_ALLOW_PRIVATE`); `lookup:`,
  `ssl:`, `timeout:` and `post:` are for tests.
  """
  alias Tejente.Networks.Settings.Application.{LoadNetworkMail, RecordNetworkMailDelivery}
  alias Tejente.Shared.Actor
  alias TejenteWeb.Mail
  alias TejenteWeb.Mail.{Address, Resend, Smtp}

  require Logger

  @timeout 15_000

  @doc "Whether a message of `network` has a way out."
  @spec enabled?(String.t()) :: boolean()
  def enabled?(network), do: match?({:ok, {:ready, _}}, load(network)) or Mail.enabled?()

  @spec deliver(String.t(), Mail.message()) :: :ok | {:error, :mail_unavailable | :mail_failed}
  def deliver(network, message) do
    case load(network) do
      {:ok, {:ready, delivery}} -> own(network, delivery, message)
      {:ok, {:unreadable, revision}} -> failed(network, revision, :unreadable, message)
      {:ok, :none} -> Mail.deliver(message)
    end
  end

  @doc """
  Sends with `delivery`, a configuration of a network, and says why it did not go (ML3). It never raises. The
  answers `:refused_address` and `:refused_port` are of the limits of what a network may write (ML6).
  """
  @spec check_delivery(map(), Mail.message()) ::
          :ok | {:error, Mail.reason() | :refused_address | :refused_port}
  def check_delivery(delivery, message) do
    attempt(delivery, message, Application.get_env(:tejente_web, __MODULE__, []))
  rescue
    exception ->
      Logger.warning("mail of a network not sent: #{inspect(exception.__struct__)}")
      {:error, :other}
  catch
    _, _ -> {:error, :other}
  end

  defp attempt(%{provider: "resend"} = delivery, message, config) do
    Resend.check_delivery(message,
      from: delivery.from,
      api_key: delivery.secret.(),
      post: config[:post]
    )
  end

  # looking the name up and the delivery share one time limit
  defp attempt(%{provider: "smtp"} = delivery, message, config) do
    total = config[:timeout] || @timeout
    started = System.monotonic_time(:millisecond)

    case resolve(delivery, config, total) do
      {:ok, ip} ->
        left = total - (System.monotonic_time(:millisecond) - started)

        Smtp.check_delivery(message,
          host: delivery.host,
          address: to_string(:inet.ntoa(ip)),
          inet6: tuple_size(ip) == 8,
          port: delivery.port,
          tls: tls(delivery.encryption),
          from: delivery.from,
          username: delivery.username,
          password: delivery.username && delivery.secret.(),
          ssl: config[:ssl],
          timeout: max(left, 1)
        )

      {:error, :unresolved} ->
        {:error, :cannot_connect}

      refused ->
        refused
    end
  end

  defp resolve(delivery, config, timeout) do
    task =
      Task.Supervisor.async_nolink(TejenteWeb.MailTasks, fn ->
        Address.resolve(delivery.host, delivery.port, config)
      end)

    case Task.yield(task, timeout) || Task.shutdown(task, :brutal_kill) do
      {:ok, resolved} -> resolved
      nil -> {:error, :timeout}
      {:exit, _} -> {:error, :other}
    end
  end

  defp tls("tls"), do: :tls
  defp tls("starttls"), do: :starttls

  defp own(network, delivery, message) do
    case check_delivery(delivery, message) do
      :ok ->
        record(network, delivery.revision, :ok)

      {:error, reason} when reason in [:refused_address, :refused_port] ->
        failed(network, delivery.revision, :cannot_connect, message)

      {:error, reason} ->
        failed(network, delivery.revision, reason, message)
    end
  end

  # the one of the instance, once; with none, or failing too, the sender answers as it does today
  defp failed(network, revision, reason, message) do
    record(network, revision, {:failed, reason})

    case Mail.deliver(message) do
      :ok -> :ok
      {:error, _} -> {:error, :mail_failed}
    end
  end

  defp load(network),
    do: LoadNetworkMail.run(%{actor: Actor.system(), network: network})

  # a message that went out stays sent even if this cannot be kept
  defp record(network, revision, result) do
    :ok =
      RecordNetworkMailDelivery.run(%{
        actor: Actor.system(),
        network: network,
        revision: revision,
        result: result
      })
  rescue
    exception ->
      Logger.warning("mail result of a network not kept: #{inspect(exception.__struct__)}")
      :ok
  end
end
