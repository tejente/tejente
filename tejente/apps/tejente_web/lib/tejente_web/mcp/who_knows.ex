defmodule TejenteWeb.Mcp.WhoKnows do
  @moduledoc """
  The `who_knows` tool (SPRINT-147, ADR-139). The knowledge context says who comes out and why; here each one
  gets their name (as `member list` gives it, never an e-mail) and what to send is written: the arguments of a
  `handoff` for a person, and of a `report_gap` when the network does not answer. It sends nothing.

  Only what this key could send is prepared: no handoff without `knowledge.handoff.write` or on a suspended
  network, no gap block without `knowledge.gap.report`.
  """
  alias Tejente.Knowledge.Search.Application.WhoKnows
  alias Tejente.Knowledge.Shared.Application.{Context, Permissions}
  alias Tejente.Networks.Memberships.Application.Permissions, as: Members
  alias TejenteWeb.Directory
  alias TejenteWeb.Mcp.{Entity, ToolKit}
  alias TejenteWeb.Uuid

  @p_read Permissions.fetch!("knowledge.claim.read")
  @p_gap Permissions.fetch!("knowledge.gap.report")
  @p_handoff Permissions.fetch!("knowledge.handoff.write")
  @p_members Members.fetch!("networks.member.read")

  # code points of the question quoted in a handoff, whose text takes 2000 characters
  @quoted 500
  # the longest question `report_gap` takes
  @max_question 2000
  @may_know 3

  def call(args, session) do
    if ToolKit.allowed?(session, @p_members),
      do:
        ToolKit.call(session, args, &run(session, &1, &2, &3),
          permission: @p_read,
          tool: :who_knows
        ),
      else: ToolKit.forbidden(session, @p_members)
  end

  defp run(%{assigns: %{actor: key, network: network}} = session, d, actor, cmd) do
    opts = %{entities: ToolKit.allowed?(session, Entity.read_permission())}

    with {:ok, result} <- WhoKnows.run(d, actor, cmd, opts),
         {:ok, members} <- Directory.members(key, network) do
      may = %{
        gap: ToolKit.allowed?(session, @p_gap),
        handoff: ToolKit.allowed?(session, @p_handoff) and Context.writable?(d)
      }

      {:ok, present(result, members, may)}
    end
  end

  defp present(r, members, may) do
    people = Enum.map(r.people, &person(&1, r, members, may))

    %{
      question: r.question,
      outcome: r.outcome,
      people: people,
      note: note(r, may)
    }
    |> put_some(:answered_by, r.answered_by)
    |> put_some(:more_people, if(r.not_shown > 0, do: r.not_shown))
    |> put_some(:you, you(r.you))
    |> put_some(:owner, owner(r.owner, members))
    |> put_some(:doors, r.doors)
    |> put_some(:gap, if(may.gap, do: gap(r.gap, r, members)))
  end

  defp person(%{actor: id, reasons: reasons, anchor: anchor}, r, members, may) do
    person = %{name: name(members, id), actor_id: id, reasons: Enum.map(reasons, &reason/1)}

    if may.handoff and addressable?(members, id),
      do: Map.put(person, :handoff, handoff(id, anchor, reasons, r.question)),
      else: person
  end

  defp reason(%{reason: :wrote} = w) do
    %{reason: :wrote, claims: w.claims, claim_ids: w.ids}
    |> put_some(:last_written, w[:last])
  end

  defp reason(reason), do: reason

  # `handoff` reads `to` as a name or an actor id: one that is another member's name would go to them.
  defp addressable?(members, id) do
    wanted = String.downcase(id)

    case Enum.find(members, &(wanted in [String.downcase(&1.name), String.downcase(&1.actor_id)])) do
      %{actor_id: ^id} -> true
      _ -> false
    end
  end

  defp name(members, id),
    do: Enum.find_value(members, id, &(&1.actor_id == id && &1.name))

  defp handoff(to, anchor, reasons, question) do
    why =
      if Enum.any?(reasons, &(&1.reason == :wrote)),
        do: "you have written about this in the network",
        else: "you are responsible for something this names"

    anchored =
      case anchor do
        {:claim, id} -> %{claim_id: id}
        {:area, id} -> %{area: id}
      end

    Map.merge(anchored, %{
      action: "send",
      request_id: Uuid.generate(),
      to: to,
      text: "I am asking you because #{why}: #{clip(question)}"
    })
  end

  defp clip(text) do
    case String.codepoints(text) do
      points when length(points) <= @quoted -> text
      points -> (points |> Enum.take(@quoted) |> Enum.join()) <> "…"
    end
  end

  defp you(nil), do: nil

  defp you(reasons) do
    note =
      if Enum.any?(reasons, &(&1.reason == :wrote)),
        do: "You wrote some of this.",
        else: "You are responsible for something this names."

    %{note: note, reasons: Enum.map(reasons, &reason/1)}
  end

  defp owner(nil, _members), do: nil

  defp owner(owner, members) do
    holders = Enum.map(owner.holders, &%{name: name(members, &1), actor_id: &1})

    %{role: owner.role, area: owner.area, holders: holders}
    |> put_some(:more_holders, if(owner.more_holders > 0, do: owner.more_holders))
    |> put_some(
      :note,
      if(holders == [], do: "Nobody holds this role: an admin of the network can give it.")
    )
  end

  defp note(r, may) do
    [
      r.people == [] && "Nobody is clearly the one who knows this.",
      r.people != [] &&
        "Who wrote about it or answers for it, not who knows most: it judges nobody.",
      r.capped && "Only the closest claims are counted.",
      (r.gap != nil and not may.gap) &&
        "This API key cannot record gaps: it lacks the permission knowledge.gap.report."
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.join(" ")
  end

  # --- the gap (WN7, WN8) ---------------------------------------------------------

  defp gap(nil, _r, _members), do: nil

  defp gap(%{similar: %{} = similar} = gap, _r, _members) do
    shown = %{question: similar.question, asked: similar.count}
    shown = put_some(shown, :area, similar.area)

    %{similar: shown}
    |> put_some(:assigned_to, gap.role)
    |> join(gap, similar.question)
  end

  defp gap(gap, r, _members) do
    block = put_some(put_some(%{}, :area, gap.area), :assigned_to, gap.role)

    cond do
      not gap.recordable ->
        Map.put(block, :note, "No gap can be recorded there now.")

      not r.concrete ->
        Map.put(
          block,
          :settle,
          "This is a topic, not a question. Settle with your user one concrete question and what it is for, " <>
            "then call who_knows again with that question."
        )

      true ->
        report =
          %{request_id: Uuid.generate(), question: r.question}
          |> put_some(:suggested_area, gap.area)
          |> put_some(:may_know, r.people |> Enum.take(@may_know) |> Enum.map(& &1.actor))

        Map.merge(block, %{
          report_gap: report,
          settle:
            "Before sending it, check with your user that this is the concrete question and what it is for; " <>
              "put what it is for in context."
        })
    end
  end

  # Joining is asking the gap's own question: it is what finds it again.
  defp join(block, gap, question) do
    if gap.recordable and length(String.codepoints(question)) <= @max_question do
      report =
        %{request_id: Uuid.generate(), question: question}
        |> put_some(:suggested_area, gap.area)

      Map.merge(block, %{
        report_gap: report,
        settle:
          "Somebody already asked: join with report_gap, saying in context what you need it for."
      })
    else
      Map.put(block, :note, "No gap can be recorded there now.")
    end
  end

  defp put_some(map, _key, value) when value in [nil, []], do: map
  defp put_some(map, key, value), do: Map.put(map, key, value)
end
