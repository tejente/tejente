defmodule TejenteWeb.Mcp.AgentKey do
  @moduledoc """
  The `agent_key` tool (SPRINT-041, AG7, AG8): the keys and OAuth connections of a network, over `AgentsAdmin`
  as the Agentes tab does. Both actions need `networks.member.manage` and the `admin` flag of the membership of
  the person behind the key. Never a secret or a hash, and there is no action that creates a key.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Networks.Memberships.Application.{ListMembers, Permissions}
  alias TejenteWeb.AgentsAdmin
  alias TejenteWeb.Mcp.ToolKit

  @manage Permissions.fetch!("networks.member.manage")
  @default_limit 20
  @max_limit 100
  @fields [
    :id,
    :kind,
    :actor_id,
    :owner,
    :name,
    :profile,
    :prefix,
    :inserted_at,
    :expires_at,
    :last_used_at
  ]

  def call(args, session) do
    ToolKit.admin_call(
      session,
      args,
      @manage,
      fn actor, network, cmd ->
        # the flag first: `AgentsAdmin` also lets the instance admin in
        with {:ok, _} <- ListMembers.run(%{actor: actor, network: network}),
             do: act(cmd[:action], session, actor, network, cmd)
      end,
      tool: :agent_key
    )
  end

  defp act(:list, _session, actor, network, cmd) do
    with {:ok, limit} <- limit(cmd),
         {:ok, agents} <- AgentsAdmin.list(actor, network) do
      matching = Enum.filter(agents, &(is_nil(cmd[:actor_id]) or &1.actor_id == cmd[:actor_id]))
      {page, rest} = matching |> after_cursor(cmd[:cursor]) |> Enum.split(limit)
      result = %{agents: Enum.map(page, &row/1), total: length(matching)}

      {:ok, if(rest == [], do: result, else: Map.put(result, :next_cursor, List.last(page).id))}
    end
  end

  defp act(:revoke, %{assigns: %{network_status: :active}}, actor, network, cmd) do
    with {:ok, id} <- required(cmd, :id),
         {:ok, kind} <- required_kind(cmd),
         :ok <- confirmed(cmd, id) do
      case AgentsAdmin.revoke(actor, network, Atom.to_string(kind), id, cmd[:reason]) do
        :ok -> {:ok, %{id: id, kind: kind, revoked: true}}
        # an unknown id and one of another network answer alike
        {:error, :not_found} -> {:error, {:not_found, :agent, id}}
        {:error, {:not_found, _, _}} -> {:error, {:not_found, :agent, id}}
        {:error, {:invalid, _, _}} -> {:error, {:not_found, :agent, id}}
        error -> error
      end
    end
  end

  defp act(:revoke, _session, _actor, network, _cmd),
    do: {:error, {:network_suspended, network}}

  defp act(_action, _session, _actor, _network, _cmd),
    do: {:error, {:invalid, __MODULE__, :action}}

  defp limit(cmd) do
    case cmd[:limit] || @default_limit do
      n when n in 1..@max_limit -> {:ok, n}
      _ -> {:error, DomainError.new(:invalid_input, "limit must be between 1 and #{@max_limit}")}
    end
  end

  # `inserted_at` goes out as the creation date
  defp row(agent) do
    agent
    |> Map.take(@fields)
    |> Map.pop(:inserted_at)
    |> then(fn {at, row} -> Map.put(row, :created_at, at) end)
  end

  # the cursor is the last agent of the page before; one that is gone starts again from the top
  defp after_cursor(agents, nil), do: agents

  defp after_cursor(agents, cursor) do
    case Enum.split_while(agents, &(&1.id != cursor)) do
      {_, [_found | rest]} -> rest
      {all, []} -> all
    end
  end

  defp required(cmd, key) do
    case cmd[key] do
      value when is_binary(value) and value != "" -> {:ok, value}
      _ -> {:error, {:invalid, __MODULE__, key}}
    end
  end

  defp required_kind(%{kind: kind}) when kind in [:key, :connection], do: {:ok, kind}
  defp required_kind(_cmd), do: {:error, {:invalid, __MODULE__, :kind}}

  defp confirmed(%{confirm: id}, id), do: :ok
  defp confirmed(_cmd, id), do: {:error, {:confirmation_required, id}}
end
