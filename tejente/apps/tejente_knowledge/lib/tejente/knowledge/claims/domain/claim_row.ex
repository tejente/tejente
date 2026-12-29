defmodule Tejente.Knowledge.Claims.Domain.ClaimRow.NotLoaded do
  @moduledoc "What was not asked of the store in a `ClaimRow`: reading it as a value raises."
  defstruct []
end

defmodule Tejente.Knowledge.Claims.Domain.ClaimRow do
  @moduledoc """
  A claim as a list reads it to decide who sees it, whether it passes the filters and where it goes in the
  order, without loading it (PF31). It is not a `Claim`: a field it does not hold raises instead of
  reading `nil`, and `text` and `source` are `%ClaimRow.NotLoaded{}` unless asked for, which no string
  function takes. Every field is that of the claim: `area`, `visibility` and `context` are what
  `AccessControl.can_see?/3` reads of an item.
  """

  alias Tejente.Knowledge.Claims.Domain.ClaimRow.NotLoaded

  @fields [
    :id,
    :area,
    :visibility,
    :context,
    :kind,
    :state,
    :type,
    :author,
    :tags,
    :valid_from,
    :valid_until
  ]

  @enforce_keys @fields
  defstruct @fields ++ [text: %NotLoaded{}, source: %NotLoaded{}]

  @type t :: %__MODULE__{}

  @doc "The row of a claim; with `words?`, also its text and the location of its source."
  @spec of(Tejente.Knowledge.Claims.Domain.Claim.t(), boolean()) :: t()
  def of(claim, words?) do
    row = struct!(__MODULE__, Map.take(claim, @fields))

    if words?,
      do: %{row | text: claim.text, source: %{location: claim.source.location}},
      else: row
  end
end
