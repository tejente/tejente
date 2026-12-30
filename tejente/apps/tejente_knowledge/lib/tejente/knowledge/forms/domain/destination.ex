defmodule Tejente.Knowledge.Forms.Domain.Destination do
  @moduledoc """
  Where the submissions of a form go (FM35), part of its version: each one opens a case on the workflow of
  the area of the form. `workflow_id` is the workflow named when it was set; `prefix` begins the name of the
  case, `highlights` are the fields shown beside its works, `name_field` one that the name of the case also
  says (only option, number or date: never free text, e-mail or phone) and `complete_first` says that the
  submission completes the first phase. Pure.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @max_prefix 100
  @max_highlights 10
  @named [:option, :number, :date]

  @type t :: %{
          workflow_id: String.t(),
          prefix: String.t() | nil,
          highlights: [String.t()],
          name_field: String.t() | nil,
          complete_first: boolean()
        }

  @doc "The destination over `fields`, or nil: an empty map is none."
  @spec validate(term(), [struct()]) :: {:ok, t() | nil} | {:error, DomainError.t()}
  def validate(nil, _fields), do: {:ok, nil}
  def validate(raw, _fields) when raw == %{}, do: {:ok, nil}

  def validate(%{} = raw, fields) do
    workflow = raw[:workflow_id]

    if not (is_binary(workflow) and workflow != "" and String.valid?(workflow)),
      do: invalid!("destination needs workflowId: the workflow of the area of the form")

    {:ok,
     %{
       workflow_id: workflow,
       prefix: prefix!(raw[:prefix]),
       highlights: highlights!(raw[:highlights], fields),
       name_field: name_field!(raw[:name_field], fields),
       complete_first:
         (raw[:completes_first_phase] || Map.get(raw, :complete_first) || false) == true
     }}
  catch
    {:invalid, message} -> {:error, DomainError.new(:invalid_input, message)}
  end

  def validate(_raw, _fields),
    do: {:error, DomainError.new(:invalid_input, "destination is an object")}

  @doc "Why a submission cannot complete `phase` (FM36), or nil."
  def blocker(%{requires_approval: true}), do: "it needs approval"
  def blocker(%{branches: [_ | _]}), do: "it asks a question"
  def blocker(%{responsible: %{system: _}}), do: "an external system does it"
  def blocker(_phase), do: nil

  defp prefix!(nil), do: nil

  defp prefix!(prefix) when is_binary(prefix) do
    if not String.valid?(prefix) or String.contains?(prefix, <<0>>),
      do: invalid!("destination: prefix has a character that cannot be stored")

    prefix = String.trim(prefix)

    cond do
      String.length(prefix) > @max_prefix ->
        invalid!("destination: prefix has at most #{@max_prefix} characters")

      prefix == "" ->
        nil

      true ->
        prefix
    end
  end

  defp prefix!(_prefix), do: invalid!("destination: prefix is a text")

  defp highlights!(nil, _fields), do: []

  defp highlights!(keys, fields) when is_list(keys) and length(keys) <= @max_highlights do
    known = Enum.map(fields, & &1.key)

    if not Enum.all?(keys, &(&1 in known)) or keys != Enum.uniq(keys),
      do: invalid!("destination: highlights are keys of fields of the form, none twice")

    keys
  end

  defp highlights!(_keys, _fields),
    do: invalid!("destination: highlights takes at most #{@max_highlights} field keys")

  defp name_field!(nil, _fields), do: nil

  defp name_field!(key, fields) do
    if not Enum.any?(fields, &(&1.key == key and &1.type in @named)),
      do: invalid!("destination: nameField is a field of type option, number or date")

    key
  end

  defp invalid!(message), do: throw({:invalid, message})
end
