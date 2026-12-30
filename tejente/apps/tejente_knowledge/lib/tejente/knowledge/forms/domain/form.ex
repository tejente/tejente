defmodule Tejente.Knowledge.Forms.Domain.Form do
  @moduledoc """
  The form of an area (FM5): `draft` → `published` ⇄ `paused` → `archived`, the last one also from a draft.
  `version` is the published one and `draft` the one being prepared, if any; `name` and `description` are
  those of the published version, or of the draft of a form never published. `visibility` and `daily_limit`
  belong to the form, not to a version, and count at once. Pure.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @enforce_keys [:id, :area, :author, :created_at]
  defstruct [
    :id,
    :area,
    :author,
    :name,
    :description,
    :version,
    :draft,
    :published_by,
    :published_at,
    :archived_by,
    :archived_at,
    :created_at,
    :updated_at,
    state: :draft,
    visibility: :inherit,
    daily_limit: 100
  ]

  @type t :: %__MODULE__{}

  @visibilities [:inherit, :listed, :hidden]
  @max_limit 10_000
  # the states that hold the one place of the area (FM7): a paused form keeps it
  @holding [:published, :paused]

  def states, do: [:draft, :published, :paused, :archived]
  def holding_states, do: @holding
  def visibilities, do: @visibilities

  def holding?(%__MODULE__{state: state}), do: state in @holding

  @doc "A new form, a draft with its version 1 to prepare. `attrs`: `id`, `area`, `by`, `at`, `name`, `description`."
  def new(attrs),
    do: %__MODULE__{
      id: attrs.id,
      area: attrs.area,
      author: attrs.by,
      name: attrs.name,
      description: attrs[:description],
      draft: 1,
      created_at: attrs.at,
      updated_at: attrs.at
    }

  @doc "Publishes the draft, if there is one, and resumes a paused form."
  def publish(%__MODULE__{state: :archived} = f, _by, _at), do: closed(f)

  def publish(%__MODULE__{state: :published, draft: nil} = f, _by, _at),
    do: error(:invalid_transition, "Form #{f.id} is published and has nothing new to publish")

  def publish(%__MODULE__{draft: nil} = f, _by, at),
    do: {:ok, %{f | state: :published, updated_at: at}}

  def publish(%__MODULE__{} = f, by, at),
    do:
      {:ok,
       %{
         f
         | state: :published,
           version: f.draft,
           draft: nil,
           published_by: by,
           published_at: at,
           updated_at: at
       }}

  def pause(%__MODULE__{state: :published} = f, at),
    do: {:ok, %{f | state: :paused, updated_at: at}}

  def pause(f, _at), do: closed(f)

  def archive(%__MODULE__{state: :archived} = f, _by, _at), do: closed(f)

  def archive(%__MODULE__{} = f, by, at),
    do: {:ok, %{f | state: :archived, archived_by: by, archived_at: at, updated_at: at}}

  @doc "Changes the visibility and the daily limit. `changes`: `visibility`, `daily_limit`, either."
  def settings(%__MODULE__{state: :archived} = f, _changes, _at), do: closed(f)

  def settings(%__MODULE__{} = f, changes, at) do
    visibility = changes[:visibility] || f.visibility
    visibility = Enum.find(@visibilities, &(&1 == visibility or "#{&1}" == visibility))
    limit = changes[:daily_limit] || f.daily_limit

    cond do
      is_nil(visibility) ->
        error(:invalid_input, "visibility is #{Enum.join(@visibilities, ", ")}")

      not (is_integer(limit) and limit in 1..@max_limit) ->
        error(:invalid_input, "dailyLimit goes from 1 to #{@max_limit}")

      true ->
        {:ok, %{f | visibility: visibility, daily_limit: limit, updated_at: at}}
    end
  end

  defp closed(f), do: error(:invalid_transition, "Form #{f.id} is #{f.state}")

  defp error(code, message), do: {:error, DomainError.new(code, message)}
end
