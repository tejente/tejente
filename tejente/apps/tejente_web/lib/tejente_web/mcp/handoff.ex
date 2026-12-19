defmodule TejenteWeb.Mcp.Handoff do
  @moduledoc """
  The `handoff` tool (ADR-046): each action is one use case of `Tejente.Knowledge.Handoffs`. Here the
  recipient and the agent, given by name, become ids, and the caller's offered keys are read:
  the knowledge context never calls the identity one.
  """
  alias Tejente.Knowledge.Handoffs.Application.{Acknowledge, Inbox, Reply, Send}
  alias Tejente.Knowledge.Shared.Application.Permissions
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias TejenteWeb.Directory
  alias TejenteWeb.Mcp.ToolKit

  @read Permissions.fetch!("knowledge.handoff.read")
  @write Permissions.fetch!("knowledge.handoff.write")

  @actions %{
    "send" => {Send, @write, true, ["requestId", "to", "text"]},
    "reply" => {Reply, @write, true, ["requestId", "handoffId", "text"]},
    "ack" => {Acknowledge, @write, true, ["requestId", "handoffId"]},
    "inbox" => {Inbox, @read, false, []}
  }

  def call(%{"action" => action} = args, session) do
    case Map.fetch(@actions, action) do
      {:ok, {use_case, permission, write?, required}} ->
        call(args, session, action, use_case, permission, write?, required)

      :error ->
        unknown_action(session, action)
    end
  end

  # Without an action there is nothing to dispatch on: say which ones there are (ADR-049).
  def call(_args, session), do: ToolKit.missing(session, :handoff, "handoff", ["action"])

  defp call(args, session, action, use_case, permission, write?, required) do
    case Enum.reject(required, &Map.has_key?(args, &1)) do
      [] ->
        ToolKit.call(session, Map.delete(args, "action"), run(session, use_case),
          permission: permission,
          write: write?,
          tool: :handoff,
          input: args
        )

      missing ->
        ToolKit.missing(session, :handoff, action, missing)
    end
  end

  defp unknown_action(session, action) do
    ToolKit.failed(
      session,
      "invalid_input",
      ~s(handoff has no action "#{action}": action is send, inbox, reply or ack.)
    )
  end

  @doc "The calling key and the ids of the keys its owner offers, as the use cases take them."
  def options(%{assigns: %{actor: key, network: network}}) do
    user = Tejente.Shared.Actor.principal_id(key)
    offered = Directory.agents(network, [%{user_id: user}])

    %{
      key: key.label || "web",
      key_id: key.id,
      available: Enum.map(Map.get(offered, user, []), & &1.id)
    }
  end

  defp run(session, use_case) do
    fn d, actor, cmd ->
      with {:ok, cmd, opts} <- prepare(use_case, session, cmd),
           do: use_case.run(d, actor, cmd, opts)
    end
  end

  defp prepare(Send, %{assigns: %{actor: key, network: network}} = session, cmd) do
    with {:ok, %{share_with: [to]}} <-
           Directory.resolve_recipients(key, network, %{share_with: [cmd.to]}),
         {:ok, members} <- Directory.members(key, network),
         {:ok, cmd} <- agent(%{cmd | to: to}, network, members) do
      holders = for m <- members, to in m.roles, do: m.actor_id
      {:ok, cmd, Map.put(options(session), :members, holders)}
    end
  end

  defp prepare(_use_case, session, cmd), do: {:ok, cmd, options(session)}

  defp agent(%{agent: name} = cmd, network, members) do
    member = Enum.find(members, &(&1.actor_id == cmd.to))
    offered = if member, do: Directory.agents(network, [member])[member.user_id], else: nil

    case Enum.find(offered || [], &(String.downcase(&1.name) == String.downcase(name))) do
      nil ->
        names = Enum.map_join(offered || [], ", ", & &1.name)

        {:error,
         DomainError.new(
           :unknown_agent,
           "No agent #{name} there. Offered: #{if names == "", do: "none", else: names}"
         )}

      found ->
        {:ok, %{cmd | agent: found}}
    end
  end

  defp agent(cmd, _network, _members), do: {:ok, cmd}
end
