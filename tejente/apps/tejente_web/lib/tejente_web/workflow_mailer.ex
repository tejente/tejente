defmodule TejenteWeb.WorkflowMailer do
  @moduledoc """
  The mail of the workflow subscriptions (ADR-125): the address and the language of the member, the mail of
  the network first and then of the instance (ADR-118). Nothing here puts an address or a text in a log: a
  failure is logged by the kind of the exception only.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.FollowMailer

  alias Tejente.Accounts.Users.Application.FindLocale
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Networks.Networks.Application.LoadNetworkConfig
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Composition, Directory, Mail}
  alias TejenteWeb.Mail.WorkflowMail

  require Logger

  @impl true
  def current(%Scope{network_id: network} = scope) do
    case Composition.load_config(network) do
      {:ok, config, _status} ->
        {:ok, Composition.deps(network, config, caller: Scope.caller(scope)).scope}

      _ ->
        :error
    end
  end

  @impl true
  def status(%Scope{network_id: network}, recipient) do
    cond do
      not Mail.enabled_for?(network) -> :no_mail
      address(network, recipient) == nil -> :no_address
      true -> :ok
    end
  end

  @impl true
  def deliver(%Scope{network_id: network}, recipient, items, %{over_limit: over_limit?}) do
    with true <- Mail.enabled_for?(network),
         %{} = to <- address(network, recipient),
         :ok <- Mail.deliver_for(network, build(network, to, items, over_limit?)) do
      :ok
    else
      {:error, :mail_failed} -> {:error, :mail_failed}
      _ -> :unavailable
    end
  rescue
    # an exception may quote the message: only its kind is said
    exception ->
      Logger.warning("workflow mail not sent: #{inspect(exception.__struct__)}")
      {:error, :mail_failed}
  catch
    _, _ -> {:error, :mail_failed}
  end

  # %{email, user_id, members} of a member with an address
  defp address(network, actor_id) do
    with {:ok, members} <- Directory.members(Actor.system(), network),
         %{} = member <- Enum.find(members, &(&1.actor_id == actor_id)),
         email when is_binary(email) <- Directory.emails([member])[member.user_id] do
      %{email: email, user_id: member.user_id, members: members}
    else
      _ -> nil
    end
  end

  defp build(network, to, items, over_limit?) do
    WorkflowMail.build(%{
      email: to.email,
      network: network,
      network_name: network_name(network),
      names: Map.new(to.members, &{&1.actor_id, &1.name}),
      locale: locale(to.user_id),
      items: items,
      over_limit: over_limit?
    })
  end

  # by user id: asking by address would put it in the log of the query
  defp locale(user_id) do
    {:ok, locale} = FindLocale.run(%{actor: Actor.user(user_id, [])})
    locale
  end

  defp network_name(network) do
    case LoadNetworkConfig.run(network) do
      {:ok, %{name: name}} -> name
      _ -> network
    end
  end
end
