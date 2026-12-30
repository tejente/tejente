defmodule TejenteWeb.Mcp.Work do
  @moduledoc """
  The `work` tool (request 17): each action is one use case of `Tejente.Knowledge.Work`. Reading needs
  `knowledge.work.read` and changing `knowledge.work.write`; the area's visibility and the rules of who may
  change what stay in the use cases. The calling key is given to them so the handoffs that assigning sends
  go out as that key. `agent`, a name or an id, becomes the agent the assignee offers here, as for a handoff:
  the knowledge context never calls the identity one.
  """
  alias Tejente.Knowledge.Shared.Application.Permissions
  alias Tejente.Knowledge.Shared.Domain.DomainError

  alias Tejente.Knowledge.Work.Application.{
    AddNote,
    Close,
    Create,
    Get,
    RemoveNote,
    Search,
    Update
  }

  alias TejenteWeb.Directory
  alias TejenteWeb.Mcp.{Handoff, Submitted, ToolKit}

  @read Permissions.fetch!("knowledge.work.read")
  @write Permissions.fetch!("knowledge.work.write")

  @actions %{
    "create" => {Create, @write, true, ["requestId", "area", "title"]},
    "update" => {Update, @write, true, ["requestId", "id"]},
    "close" => {Close, @write, true, ["requestId", "id", "outcome", "reason"]},
    "note" => {AddNote, @write, true, ["requestId", "id", "note"]},
    "note-remove" => {RemoveNote, @write, true, ["requestId", "id", "noteId"]},
    "get" => {Get, @read, false, ["id"]},
    "search" => {Search, @read, false, []}
  }

  def read_permission, do: @read

  def call(%{"action" => action} = args, session) do
    case Map.fetch(@actions, action) do
      {:ok, {use_case, permission, write?, required}} ->
        call(args, session, action, use_case, permission, write?, required)

      :error ->
        ToolKit.failed(
          session,
          "invalid_input",
          ~s(work has no action "#{action}": action is create, search, get, update, note, note-remove or close.)
        )
    end
  end

  def call(_args, session), do: ToolKit.missing(session, :work, "work", ["action"])

  defp call(args, session, action, use_case, permission, write?, required) do
    case Enum.reject(required, &Map.has_key?(args, &1)) do
      [] ->
        ToolKit.call(session, Map.delete(args, "action"), run(session, use_case),
          permission: permission,
          write: write?,
          tool: :work,
          input: args
        )

      missing ->
        ToolKit.missing(session, :work, action, missing)
    end
  end

  defp run(session, use_case) do
    fn d, actor, cmd ->
      with {:ok, cmd} <- agent(session, cmd),
           {:ok, result} <- use_case.run(d, actor, cmd, options(session, use_case, cmd)),
           do: {:ok, result |> readable() |> Submitted.address(session.assigns.network)}
    end
  end

  # Closing a phase that needs approval, or leaving it blocked by its exit, asks whether this key may decide
  # (ADR-081, ADR-082).
  defp options(session, Close, _cmd),
    do:
      Map.put(
        Handoff.options(session),
        :decide,
        ToolKit.allowed?(session, "knowledge.claim.decide")
      )

  # Starting a work given to an agent asks whether that agent is still offered, also when the caller is another
  # person: the ids every member offers.
  defp options(
         %{assigns: %{actor: key, network: network}} = session,
         Update,
         %{state: state}
       )
       when state in [:in_progress, "in_progress"] do
    options = Handoff.options(session)

    case Directory.members(key, network) do
      {:ok, members} ->
        offered = network |> Directory.agents(members) |> Map.values() |> Enum.concat()
        Map.put(options, :offered, Enum.map(offered, & &1.id))

      {:error, _} ->
        options
    end
  end

  defp options(session, Update, %{state: state}) when state in [:blocked, "blocked"],
    do: options(session, Close, %{})

  defp options(session, _use_case, _cmd), do: Handoff.options(session)

  # Resolved only when it names the one assignee of the call; otherwise the use case says what is wrong.
  defp agent(%{assigns: %{actor: key, network: network}}, %{agent: wanted} = cmd) do
    with [actor_id] <- Enum.uniq(cmd[:assignees] || cmd[:assign] || []),
         {:ok, members} <- Directory.members(key, network),
         %{} = member <- Enum.find(members, &(&1.actor_id == actor_id)) do
      offered = Map.get(Directory.agents(network, [member]), member.user_id, [])
      resolve(cmd, offered, wanted)
    else
      {:error, _} = error -> error
      _ -> {:ok, cmd}
    end
  end

  defp agent(_session, cmd), do: {:ok, cmd}

  defp resolve(cmd, offered, wanted) do
    case Enum.find(offered, &(&1.id == wanted)) ||
           Enum.find(offered, &(String.downcase(&1.name) == String.downcase(wanted))) do
      nil ->
        names = Enum.map_join(offered, ", ", & &1.name)

        {:error,
         DomainError.new(
           :unknown_agent,
           "No agent #{wanted} there. Offered: #{if names == "", do: "none", else: names}"
         )}

      found ->
        {:ok, %{cmd | agent: found}}
    end
  end

  # A handoff that did not go out says why, as words and not as a tuple.
  defp readable(%{handoffs: handoffs} = result),
    do: %{result | handoffs: Enum.map(handoffs, &handoff/1)}

  defp readable(result), do: result

  defp handoff(%{to: to, status: {:failed, code}}), do: %{to: to, status: :failed, error: code}
  defp handoff(handoff), do: handoff
end
