defmodule TejenteWeb.Mail.AccountMail do
  @moduledoc """
  ML8 (ADR-116): what lets a person into their account (recovery link, sign-in code, PIN to connect an agent,
  password notice). **Every such message is sent through here**: the choice of the mail lives only in this
  module. A person of exactly one network, suspended ones counted, and no platform account gets it as a message
  of that network (`Mail.deliver_for/2`); anyone else only by the mail of the instance, because whoever runs the
  mail server of a network reads what goes through it and an account opens all its networks.

  The choice is made when the message is sent, never earlier. Nothing here logs an address, an account or what
  a message holds.
  """
  alias Tejente.Accounts.Users.Application.FindUserIdByEmail
  alias Tejente.Networks.Memberships.Application.ListMyNetworks
  alias Tejente.Networks.Settings.Application.AnyNetworkMail
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Mail, PlatformAccounts}

  require Logger

  @doc "Whether the recovery of an account exists (ML9): some mail, of the instance or of an active network."
  @spec available?() :: boolean()
  def available? do
    Mail.enabled?() or match?({:ok, true}, AnyNetworkMail.run(%{actor: Actor.system()}))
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
  answer takes the same whoever the address is of. Returns `:ok` at once.
  """
  @spec deliver_later((-> Mail.message())) :: :ok
  def deliver_later(build) do
    {:ok, _pid} =
      Task.Supervisor.start_child(TejenteWeb.MailTasks, fn ->
        try do
          deliver(build.())
        rescue
          exception ->
            Logger.warning("account mail not sent: #{inspect(exception.__struct__)}")
        catch
          # an exit would report the message with the process
          kind, _ -> Logger.warning("account mail not sent: #{kind}")
        end
      end)

    :ok
  end

  defp why(:mail_unavailable), do: "no mail for this account"
  defp why(reason), do: to_string(reason)

  defp network_of(email) do
    with {:ok, user_id} <- FindUserIdByEmail.run(%{actor: Actor.system(), email: email}),
         false <- PlatformAccounts.platform?(user_id),
         {:ok, [%{id: network}]} <- ListMyNetworks.run(user_id) do
      {:ok, network}
    else
      _ -> :instance
    end
  end
end
