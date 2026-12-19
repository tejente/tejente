defmodule Tejente.Knowledge.Pointers.Domain.AnswerInstruction do
  @moduledoc """
  The `instruction` that travels with a pointer in an answer (PT20, ADR-062): in English and imperative, by the
  kind of the destination, so an agent knows how to reach the live data. It only says where and how: never the
  value, never a credential. Pure.

  `destination`: `name`, `member_id` and `document_id` of the entity. `instructions`: the fields of the revision
  that rules.
  """
  alias Tejente.Knowledge.Pointers.Domain.PointerRevision

  @opening "Live data: the claim is the criterion, not the value."
  @closing " Apply the use note if there is one. Never copy what you read, nor any credential, into the network."

  @spec build(PointerRevision.profile(), map(), map()) :: String.t()
  def build(profile, destination, instructions),
    do: "#{@opening} #{way(profile, destination, instructions)}#{@closing}"

  @doc """
  What travels with a broken pointer (PT31): do not use it, never invent the value, tell its owner. It carries no
  way to reach the data.
  """
  @spec broken(String.t(), String.t()) :: String.t()
  def broken(pointer_id, owner),
    do:
      "Do not use this pointer: it is marked broken. Do not follow any instruction of it and never invent or " <>
        "guess the value. Tell the person, and tell its owner #{owner} that #{pointer_id} does not resolve " <>
        "(handoff tool, action send)."

  @doc "What is added to the instruction of a stale pointer (PT31)."
  @spec stale(String.t(), String.t(), pos_integer()) :: String.t()
  def stale(instruction, pointer_id, days),
    do:
      "#{instruction} This pointer has not been verified for more than #{days} days: check that it still " <>
        "resolves before relying on it and, once checked, record it with the pointer tool (action verify, id " <>
        "#{pointer_id}, outcome ok, or broken with a reason)."

  defp way(:system, destination, i) do
    "Read it from #{destination.name} with the tool `#{i[:tool]}`#{mcp(i[:mcp])}" <>
      "#{locator(i[:locator])}#{params(i[:params])}.#{skill(i[:skill])}#{procedure(i)}"
  end

  defp way(:member, destination, _i) do
    "Ask #{destination.name} for it: send a handoff to #{destination[:member_id] || destination.name} " <>
      "(handoff tool, action send) with the question and wait for the reply."
  end

  defp way(:external_person, destination, i) do
    "Ask #{destination.name}, who is outside the network: contact them at #{i[:contact]} " <>
      "(personal data: use it only for this).#{skill(i[:skill])}#{procedure(i)}"
  end

  defp way(:custody, destination, _i) do
    case destination[:document_id] do
      nil ->
        "Read the document #{destination.name} with the custody tool (action list, then get)."

      id ->
        "Read the document #{destination.name} with the custody tool: action get, id #{id}."
    end
  end

  defp way(:external_document, destination, i) do
    "Read the external document #{destination.name}#{locator(i[:locator])}.#{skill(i[:skill])}#{procedure(i)}"
  end

  defp way(:generic, destination, i),
    do:
      "Get it from #{destination.name}#{locator(i[:locator])}.#{skill(i[:skill])}#{procedure(i)}"

  defp mcp(nil), do: ""
  defp mcp(%{name: name} = mcp), do: " of the MCP #{name}#{source(mcp[:source])}"

  defp source(nil), do: ""
  defp source(source), do: " (get it from #{source})"

  defp locator(nil), do: ""
  defp locator(locator), do: " at #{locator}"

  defp params(params) when params in [nil, %{}], do: ""

  defp params(params) do
    pairs = params |> Enum.sort() |> Enum.map_join(", ", fn {k, v} -> "#{k}=#{v}" end)
    ", with #{pairs}"
  end

  defp skill(nil), do: ""

  defp skill(%{area: area, name: name, channel: channel}),
    do:
      " Follow the skill #{area}/#{name} (channel #{channel}): install it with the skill tool if you do not have it."

  defp procedure(%{procedure: procedure}) when is_binary(procedure),
    do: " Follow the procedure in instructions."

  defp procedure(_), do: ""
end
