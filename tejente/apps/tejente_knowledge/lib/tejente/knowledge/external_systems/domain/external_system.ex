defmodule Tejente.Knowledge.ExternalSystems.Domain.ExternalSystem do
  @moduledoc """
  A system outside Tejente that may receive the cases of a network (ADR-141). `confirmed` holds the values in
  use, which a PIN and a test made good; `draft` those that wait for them. Both may be there: while a change
  waits, the previous values go on. A disabled system uses neither.
  """
  alias Tejente.Knowledge.ExternalSystems.Domain.{Endpoint, Signature}

  @max_name 80

  defstruct [
    :id,
    :name,
    :created_by,
    :created_at,
    :confirmed,
    :draft,
    :last_test,
    disabled: false,
    tests: [],
    # came in with an import and was never confirmed here (ADR-158)
    waits_confirmation: false
  ]

  @type last_test :: %{result: atom(), status: integer() | nil, at: DateTime.t()}
  @type t :: %__MODULE__{
          id: String.t(),
          name: String.t(),
          created_by: String.t(),
          created_at: DateTime.t(),
          confirmed: Endpoint.t() | nil,
          draft: Endpoint.t() | nil,
          last_test: last_test() | nil,
          disabled: boolean(),
          tests: [DateTime.t()],
          waits_confirmation: boolean()
        }

  @doc "`{:ok, name}` without the spaces around it, or `:error`."
  @spec name(term()) :: {:ok, String.t()} | :error
  def name(value) when is_binary(value) do
    name = String.trim(value)

    if name != "" and String.valid?(name) and String.length(name) <= @max_name and
         not String.match?(name, ~r/[\p{Cc}]/u),
       do: {:ok, name},
       else: :error
  end

  def name(_value), do: :error

  @spec new(String.t(), String.t(), String.t(), Endpoint.areas(), String.t(), DateTime.t()) :: t()
  def new(id, name, url, areas, actor, now) do
    %__MODULE__{
      id: id,
      name: name,
      created_by: actor,
      created_at: now,
      draft: %Endpoint{url: url, secret: Signature.new_secret(), areas: areas}
    }
  end

  @spec state(t()) :: :pending | :active | :disabled
  def state(%__MODULE__{disabled: true}), do: :disabled
  def state(%__MODULE__{draft: nil, confirmed: %Endpoint{}}), do: :active
  def state(%__MODULE__{}), do: :pending

  @doc "The values to send with, or nil when nothing may be sent."
  @spec in_use(t()) :: Endpoint.t() | nil
  def in_use(%__MODULE__{disabled: true}), do: nil
  def in_use(%__MODULE__{confirmed: confirmed}), do: confirmed

  @doc """
  Whether the system may be told of what is in `area` now: it has values in use whose areas name it, each by
  itself. The state does not say it: with a change waiting it is `:pending` and the confirmed values go on.
  """
  @spec allows?(t(), String.t()) :: boolean()
  def allows?(%__MODULE__{} = system, area) do
    case in_use(system) do
      nil -> false
      %Endpoint{areas: areas} -> Endpoint.within?([area], areas)
    end
  end

  @doc """
  Whether a phase of `area` may wait for this system: it came in with an import and, once confirmed, is told of
  it. Nothing is sent to it before.
  """
  @spec awaits?(t(), String.t()) :: boolean()
  def awaits?(
        %__MODULE__{waits_confirmation: true, disabled: false, draft: %Endpoint{areas: areas}},
        area
      ),
      do: Endpoint.within?([area], areas)

  def awaits?(%__MODULE__{}, _area), do: false

  @doc "The values as the administrator last wrote them."
  @spec current(t()) :: Endpoint.t()
  def current(%__MODULE__{draft: nil, confirmed: confirmed}), do: confirmed
  def current(%__MODULE__{draft: draft}), do: draft

  @doc "Whether there are values waiting for a PIN."
  @spec needs_pin?(t()) :: boolean()
  def needs_pin?(%__MODULE__{draft: %Endpoint{pin_at: nil}}), do: true
  def needs_pin?(%__MODULE__{}), do: false

  @doc """
  Writes new values: `changes` may hold `:name`, `:url`, `:areas` and `:new_secret?`. Another address, a new
  secret and wider areas wait for a PIN and a test; areas taken away leave the values in use at once. Returns
  the system, the new secret if one was made, and `pin?`: whether this change asks for a PIN.
  """
  @spec change(t(), map()) :: {t(), %{secret: String.t() | nil, pin?: boolean()}}
  def change(%__MODULE__{} = system, changes) do
    # what cannot be read is only replaced by an address written again: until then it is left as it is
    if Endpoint.unreadable?(current(system)) and not Map.has_key?(changes, :url),
      do: {rename(system, changes), %{secret: nil, pin?: false}},
      else: rewrite(system, changes)
  end

  defp rename(system, changes), do: %{system | name: Map.get(changes, :name, system.name)}

  defp rewrite(system, changes) do
    before = current(system)
    fresh = fresh_secret(before, changes)
    url = Map.get(changes, :url, before.url)
    areas = Map.get(changes, :areas, before.areas)
    wanted = %Endpoint{url: url, secret: fresh || before.secret, areas: areas}

    confirmed = narrow(system.confirmed, areas)
    draft = draft(confirmed, system.draft, wanted)
    pin? = draft != nil and draft.pin_at == nil and not covered?(before, wanted)
    changed = %{rename(system, changes) | confirmed: confirmed, draft: draft}

    {%{changed | last_test: kept_test(system, draft)}, %{secret: fresh, pin?: pin?}}
  end

  defp fresh_secret(before, changes) do
    if Map.get(changes, :new_secret?, false) or before.secret == nil,
      do: Signature.new_secret()
  end

  # nothing waits when what is wanted is what is already confirmed
  defp draft(
         %Endpoint{url: url, secret: secret, areas: areas},
         _draft,
         %Endpoint{url: url, secret: secret, areas: areas}
       ),
       do: nil

  # the PIN already given stays for the same address and secret, and no more areas
  defp draft(_confirmed, draft, wanted),
    do: %{wanted | pin_at: if(covered?(draft, wanted), do: draft.pin_at)}

  defp narrow(nil, _areas), do: nil

  defp narrow(%Endpoint{} = confirmed, areas),
    do: %{confirmed | areas: Endpoint.intersect(confirmed.areas, areas)}

  defp covered?(nil, _wanted), do: false

  defp covered?(%Endpoint{} = e, wanted),
    do:
      e.url == wanted.url and e.secret == wanted.secret and
        Endpoint.within?(wanted.areas, e.areas)

  # what the last test said is of an address that may be gone
  defp kept_test(%{draft: draft} = system, draft), do: system.last_test

  defp kept_test(%{draft: %{url: url, secret: secret}} = system, %{url: url, secret: secret}),
    do: system.last_test

  defp kept_test(_system, _draft), do: nil

  @spec pin_confirmed(t(), DateTime.t()) :: t()
  def pin_confirmed(%__MODULE__{draft: %Endpoint{} = draft} = system, now),
    do: %{system | draft: %{draft | pin_at: now}}

  @doc "The test was answered 200: what waited is now what is used."
  @spec activate(t()) :: t()
  def activate(%__MODULE__{draft: %Endpoint{} = draft} = system),
    do: %{system | confirmed: %{draft | pin_at: nil}, draft: nil, waits_confirmation: false}

  @doc "Whether `tested` is still what waits for the test."
  @spec still_tested?(t(), Endpoint.t()) :: boolean()
  def still_tested?(%__MODULE__{disabled: false, draft: %Endpoint{} = draft}, tested),
    do:
      draft.url == tested.url and draft.secret == tested.secret and draft.pin_at == tested.pin_at

  def still_tested?(%__MODULE__{}, _tested), do: false

  @spec disable(t()) :: t()
  def disable(%__MODULE__{} = system), do: %{system | disabled: true}

  @doc """
  Nothing is used again until a test is answered 200. What was confirmed needs no other PIN; a change that was
  waiting for one still does.
  """
  @spec enable(t(), DateTime.t()) :: t()
  def enable(%__MODULE__{disabled: true} = system, now) do
    draft = system.draft || %{system.confirmed | pin_at: now}
    %{system | disabled: false, confirmed: nil, draft: draft, last_test: nil}
  end

  @doc "Takes one of the `limit` tests of the last hour, or `:limit`."
  @spec take_test(t(), DateTime.t(), pos_integer()) :: {:ok, t()} | :limit
  def take_test(%__MODULE__{} = system, now, limit) do
    since = DateTime.add(now, -3600, :second)
    recent = Enum.filter(system.tests, &(DateTime.compare(&1, since) == :gt))

    if length(recent) < limit,
      do: {:ok, %{system | tests: recent ++ [now]}},
      else: :limit
  end

  @doc "The system without its secrets, for who only looks at it."
  @spec redact(t()) :: t()
  def redact(%__MODULE__{} = system),
    do: %{system | confirmed: without(system.confirmed), draft: without(system.draft)}

  defp without(nil), do: nil
  defp without(%Endpoint{} = endpoint), do: %{endpoint | secret: nil}
end
