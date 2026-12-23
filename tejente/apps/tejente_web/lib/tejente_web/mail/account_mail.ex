defmodule TejenteWeb.Mail.AccountMail do
  @moduledoc """
  ML8 (ADR-118): what lets a person into their account (recovery link, sign-in code, PIN to connect an agent,
  password notice). **Every such message is sent through here**: the choice of the mail lives only in this
  module. A person of exactly one network, suspended ones counted, and no platform account gets it as a message
  of that network (`Mail.deliver_for/2`) while it is active; anyone else only by the mail of the instance,
  because whoever runs the mail server of a network reads what goes through it and an account opens all its
  networks. The mail of a suspended network carries none of these (ML8), as it does not count for ML9.

  The choice is made when the message is sent, never earlier. Nothing here logs an address, an account or what
  a message holds.

  `config :tejente_web, #{inspect(__MODULE__)}, shutdown:` (tests) is how long a send under way may take when
  the server stops.
  """
  alias Tejente.Accounts.Users.Application.FindUserIdByEmail
  alias Tejente.Networks.Memberships.Application.ListMyNetworks
  alias Tejente.Networks.Settings.Application.AnyNetworkMail
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Mail, PlatformAccounts}

  require Logger

  # one send by the mail of a network (15 s), the one by the instance after it fails (15 s) and some margin
  @shutdown 40_000

  @doc "Whether the recovery of an account exists (ML9): some mail, of the instance or of an active network."
  @spec available?() :: boolean()
  def available? do
    Mail.enabled?() or match?({:ok, true}, AnyNetworkMail.run(%{actor: Actor.system()}))
  end

  @doc "Whether a message to the account `user_id` has a way out now (ML10). Only to that person."
  @spec reaches?(String.t()) :: boolean()
  def reaches?(user_id) do
    case network_of_user(user_id) do
      {:ok, network} -> Mail.enabled_for?(network)
      :instance -> Mail.enabled?()
    end
  end

  @doc "Whether the messages of the accounts of `network` alone have a way out (ML10)."
  @spec network_has_mail?(String.t()) :: boolean()
  def network_has_mail?(network) do
    Mail.enabled?() or
      match?({:ok, true}, AnyNetworkMail.run(%{actor: Actor.system(), network: network}))
  end

  @doc "Chooses the mail of the account of `message.to` and sends by it."
  @spec deliver(Mail.message()) :: :ok | {:error, :mail_unavailable | :mail_failed}
  def deliver(message) do
    answer =
      case network_of(message.to) do
        {:ok, network} -> Mail.deliver_for(network, message)
        :instance -> Mail.deliver(message)
      end

    with {:error, reason} <- answer do
      Logger.warning("account mail not sent: " <> why(reason))
      answer
    end
  end

  @doc """
  `deliver/1` outside the request (ML9): the message is written, its mail chosen and sent in a task, so the
  answer takes the same whoever the address is of. A send under way when the server stops is given the time of
  one send and its fallback, and said in the log if it is cut short. Returns `:ok` at once.
  """
  @spec deliver_later((-> Mail.message())) :: :ok
  def deliver_later(build) do
    limit = Application.get_env(:tejente_web, __MODULE__, [])[:shutdown] || @shutdown

    {:ok, _pid} =
      Task.Supervisor.start_child(TejenteWeb.MailTasks, fn -> guard(build, limit) end,
        # the margin lets the line of a send cut short be written before the supervisor kills
        shutdown: limit + 1_000
      )

    :ok
  end

  # trapping exits, or the signal of the supervisor would end the task at once; the send runs apart so that
  # this process can still hear it
  defp guard(build, limit) do
    Process.flag(:trap_exit, true)
    send = Task.async(fn -> quietly(build) end)
    await(send, limit)
  end

  defp await(%Task{ref: ref, pid: pid} = send, limit) do
    receive do
      {^ref, _} ->
        Process.demonitor(ref, [:flush])

      {:DOWN, ^ref, :process, _, _} ->
        :ok

      {:EXIT, from, :shutdown} when from != pid ->
        if is_nil(Task.yield(send, limit) || Task.shutdown(send, :brutal_kill)),
          do: Logger.warning("account mail not sent: cut short by the server stopping")
    end
  end

  defp quietly(build) do
    deliver(build.())
  rescue
    exception -> Logger.warning("account mail not sent: #{inspect(exception.__struct__)}")
  catch
    # an exit would report the message with the process
    kind, _ -> Logger.warning("account mail not sent: #{kind}")
  end

  defp why(:mail_unavailable), do: "no mail for this account"
  defp why(reason), do: to_string(reason)

  defp network_of(email) do
    case FindUserIdByEmail.run(%{actor: Actor.system(), email: email}) do
      {:ok, user_id} -> network_of_user(user_id)
      _ -> :instance
    end
  end

  defp network_of_user(user_id) do
    with false <- PlatformAccounts.platform?(user_id),
         {:ok, [%{id: network, status: :active}]} <- ListMyNetworks.run(user_id) do
      {:ok, network}
    else
      _ -> :instance
    end
  end
end
