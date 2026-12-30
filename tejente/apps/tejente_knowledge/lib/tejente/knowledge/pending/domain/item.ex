defmodule Tejente.Knowledge.Pending.Domain.Item do
  @moduledoc """
  One thing waiting for an actor and a key (PN1). `urgency` is `:blocks` (others wait for it), `:expires`
  (it lapses at `expires_at`) or `:normal`. `covers` names items of other sources that are this same matter
  (PN6). `since` is nil when nothing says since when. `raw` is what its source keeps to describe it; `summary` and `closes_with` are filled only for
  the items that are served, with `view`: what a screen needs to write the item in its own language
  (`%{label, text, open, ...}`, `text` being what people wrote and `open` where it is seen). `variant` tells
  apart, between the keys of one person, two items with the same id that are not the same thing (PN22).
  """
  @enforce_keys [:type, :id, :since, :urgency]
  defstruct [
    :type,
    :id,
    :area,
    :since,
    :urgency,
    :expires_at,
    :summary,
    :closes_with,
    :raw,
    :view,
    :variant,
    covers: []
  ]

  @type type ::
          :handoff
          | :decision
          | :gap
          | :work
          | :document
          | :expiring
          | :skill_update
          | :access
          | :pointer
          | :workflow
          | :case
          | :form
  @type urgency :: :blocks | :expires | :normal
  @type t :: %__MODULE__{}
end
