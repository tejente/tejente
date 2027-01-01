defmodule Tejente.Knowledge.Exports.Domain.Export do
  @moduledoc """
  One export of a whole network (EX1). It is `:preparing` until a server makes it `:ready` or `:failed`; a
  `:removed` one is only what is left to clean up. A ready or failed one lasts seven days (EX9), and is then
  `:expired` until the sweep removes it. `refs` are every content the vault was ever asked to keep for it, so
  that none is left behind whatever server wrote it; `ref` is the one it is downloaded from. `protection` says a
  password was chosen (ADR-160): while it is prepared it keeps the derived key, sealed, which the store drops
  once the job is over.
  """
  @derive {Inspect, except: [:protection]}
  defstruct [
    :id,
    :requested_by,
    :requested_at,
    :holder,
    :ref,
    :size,
    :ready_at,
    :expires_at,
    :failure,
    :failure_detail,
    :protection,
    state: :preparing,
    progress: %{"step" => "waiting", "done" => 0, "total" => 0},
    refs: [],
    attempts: 0
  ]

  @type state :: :preparing | :ready | :failed | :removed
  @type t :: %__MODULE__{}

  # seven days
  @retention 7 * 86_400

  @doc "What the sealed key of a password is bound to."
  def seal_context(network, id), do: "export:" <> network <> ":" <> id

  @doc "How long a ready or failed export stays, in seconds."
  def retention_seconds, do: @retention

  @spec new(String.t(), String.t(), DateTime.t()) :: t()
  def new(id, actor, now), do: %__MODULE__{id: id, requested_by: actor, requested_at: now}

  @spec expired?(t(), DateTime.t()) :: boolean()
  def expired?(%__MODULE__{expires_at: nil}, _now), do: false

  def expired?(%__MODULE__{expires_at: expires_at}, now),
    do: DateTime.compare(expires_at, now) != :gt

  @spec downloadable?(t(), DateTime.t()) :: boolean()
  def downloadable?(%__MODULE__{state: :ready} = export, now), do: not expired?(export, now)
  def downloadable?(%__MODULE__{}, _now), do: false

  @doc "What an administrator sees of it: nothing of where or by whom it is kept."
  @spec view(t(), DateTime.t()) :: map()
  def view(%__MODULE__{} = export, now) do
    %{
      id: export.id,
      state: if(expired?(export, now), do: :expired, else: export.state),
      progress: export.progress,
      requested_by: export.requested_by,
      requested_at: export.requested_at,
      ready_at: export.ready_at,
      expires_at: export.expires_at,
      size: export.size,
      protected?: export.protection != nil,
      failure: export.failure,
      failure_detail: export.failure_detail
    }
  end
end
