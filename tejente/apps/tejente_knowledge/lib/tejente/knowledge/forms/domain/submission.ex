defmodule Tejente.Knowledge.Forms.Domain.Submission do
  @moduledoc """
  What somebody sent through a form (FM8): the data by field, with the version and the origin it came with,
  apart from any work. `received` → `processed`, `spam` or `deleted`. A deleted one keeps who and when and
  no data; spam loses its data by itself after 30 days (`purge/1`).

  One that came by an open link (FM61) has no sender: it keeps the link and the name it had.

  Of a form with a destination (FM39), `case_id` is the case it opened and `case_code` the code of its name;
  while there is none, `case_error` says why it could not be opened, with no submitted data. Pure.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @enforce_keys [:id, :form_id, :version, :area, :origin, :submitted_at]
  defstruct [
    :id,
    :form_id,
    :version,
    :area,
    :origin,
    :submitted_by,
    :submitted_at,
    :data,
    :processed_by,
    :processed_at,
    :spam_by,
    :spam_at,
    :deleted_by,
    :deleted_at,
    :case_id,
    :case_code,
    :case_error,
    :link_id,
    :link_name,
    state: :received
  ]

  @type t :: %__MODULE__{}

  # where it came from: an agent over MCP, the private web page or an open link
  @origins [:agent, :web, :link]
  @states [:received, :processed, :spam, :deleted]

  def origins, do: @origins
  def states, do: @states

  @doc "`attrs`: `id`, `form_id`, `version`, `area`, `origin`, `by`, `at`, `data`; of an open link, `link_id` and `link_name`."
  def new(%{origin: origin} = attrs) when origin in @origins,
    do: %__MODULE__{
      id: attrs.id,
      form_id: attrs.form_id,
      version: attrs.version,
      area: attrs.area,
      origin: origin,
      submitted_by: attrs.by,
      submitted_at: attrs.at,
      data: attrs.data,
      link_id: attrs[:link_id],
      link_name: attrs[:link_name]
    }

  def process(%__MODULE__{state: :received} = s, by, at),
    do: {:ok, %{s | state: :processed, processed_by: by, processed_at: at}}

  def process(s, _by, _at), do: closed(s)

  def spam(%__MODULE__{state: state} = s, by, at) when state in [:received, :processed],
    do: {:ok, %{s | state: :spam, spam_by: by, spam_at: at}}

  def spam(s, _by, _at), do: closed(s)

  def delete(%__MODULE__{state: :deleted} = s, _by, _at), do: closed(s)

  def delete(%__MODULE__{} = s, by, at),
    do: {:ok, purge(%{s | state: :deleted, deleted_by: by, deleted_at: at})}

  @doc "It opened the case `case_id`: the network processed it."
  def opened(%__MODULE__{state: :received, case_id: nil} = s, case_id, code, by, at),
    do: %{
      s
      | state: :processed,
        processed_by: by,
        processed_at: at,
        case_id: case_id,
        case_code: code,
        case_error: nil
    }

  @doc "Its case could not be opened for `why`."
  def not_opened(%__MODULE__{} = s, why), do: %{s | case_error: why}

  @doc "Without its data, for good."
  def purge(%__MODULE__{} = s), do: %{s | data: nil}

  defp closed(s),
    do:
      {:error,
       DomainError.new(:invalid_transition, "Submission #{s.id} is #{s.state}: it stays as it is")}
end
