defmodule Tejente.Knowledge.ExternalSystems.Application.Support do
  @moduledoc "What the use cases of external systems share: who may, the lock, the history and the PIN."
  alias Tejente.Knowledge.ExternalSystems.Domain.{Endpoint, ExternalSystem, PinDelivery}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.Tx
  alias Tejente.Shared.{Actor, SixDigitCode}

  # One writer of systems per network at a time: the limits are counted and written without races.
  @lock "_external_systems"

  # the limits of the PINs of the one-time secrets; per system by day, since a system lives on
  @per_email 3
  @per_ip 10
  @per_system 10
  @hour 3600
  @day 86_400

  @doc """
  Whoever asks, when they are an administrator of the network now (XS2). An agent key is refused whatever
  it may do.
  """
  @spec admin!(Deps.t(), Actor.t() | term()) :: %{actor_id: String.t(), email: String.t()}
  def admin!(%Deps{} = d, %Actor{kind: :user} = actor) do
    case d.administrators.find(d.scope, actor) do
      {:ok, admin} -> admin
      :error -> forbidden!()
    end
  end

  def admin!(_d, _actor), do: forbidden!()

  defp forbidden!,
    do: Context.fail!(:forbidden, "Only an administrator of the network can do that")

  def transaction(%Deps{} = d, fun), do: d.uow.in_area(d.scope, @lock, fun)

  @doc "`transaction/2` with the lock of an area too, for what also reads the works of its cases."
  def transaction(%Deps{} = d, area, fun), do: d.uow.in_areas(d.scope, [@lock, area], fun)

  @spec must(Deps.t(), Tx.reader(), term()) :: ExternalSystem.t()
  def must(%Deps{} = d, reader, id) do
    (is_binary(id) && d.external_systems.get(reader, id)) ||
      Context.fail!(:not_found, "External system not found")
  end

  def log(%Deps{} = d, tx, system, action, actor) do
    d.external_systems.log(tx, %{
      id: Context.next_id(d, "extsyslog"),
      system_id: system.id,
      action: action,
      actor: actor,
      at: Context.now(d)
    })
  end

  def name!(value) do
    case ExternalSystem.name(value) do
      {:ok, name} -> name
      :error -> invalid!(:name)
    end
  end

  def url!(%Deps{} = d, value) do
    case Tejente.Knowledge.ExternalSystems.Domain.Address.parse(value) do
      {:ok, url} ->
        if d.webhooks.accepts?(d.scope, url),
          do: url,
          else: Context.fail!(:insecure_address, "The address has to be https")

      :error ->
        invalid!(:url)
    end
  end

  def areas!(_d, :all), do: :all

  def areas!(%Deps{} = d, [_ | _] = areas) do
    areas = areas |> Enum.uniq() |> Enum.sort()

    for area <- areas do
      (is_binary(area) && d.areas.get(d.scope, area)) ||
        Context.fail!(:area_not_found, "Area not found")
    end

    areas
  end

  def areas!(_d, _other), do: invalid!(:areas)

  defp invalid!(field),
    do: Context.fail!(:invalid_input, "The #{field} is not valid", %{field: field})

  def free_name!(%Deps{} = d, tx, name, own_id) do
    taken? =
      Enum.any?(
        d.external_systems.list(tx),
        &(&1.id != own_id and String.downcase(&1.name) == String.downcase(name))
      )

    if taken?, do: Context.fail!(:name_taken, "Another system has that name"), else: :ok
  end

  def mail!(true), do: :ok
  def mail!(_), do: Context.fail!(:mail_unavailable, "Without mail there is no PIN")

  @doc "A PIN before it is kept: its hash is computed outside the lock, as it takes long."
  def new_pin(ip), do: {SixDigitCode.generate(), SixDigitCode.ip_hash("external-system", ip)}

  @doc "Keeps the PIN of a system, within the limits, and returns what the mail needs (XS4)."
  @spec issue!(Deps.t(), Tx.t(), ExternalSystem.t(), map(), tuple()) :: PinDelivery.t()
  def issue!(%Deps{} = d, tx, system, admin, {{pin, salt, hash}, ip_hash}) do
    now = Context.now(d)
    :ok = d.external_systems.purge_pins(tx, DateTime.add(now, -@day, :second))
    within_limits!(d, tx, system, admin.email, ip_hash)
    expires_at = DateTime.add(now, SixDigitCode.ttl_seconds(), :second)

    :ok =
      d.external_systems.add_pin(tx, %{
        id: Context.next_id(d, "extsyspin"),
        system_id: system.id,
        requester: admin.actor_id,
        email: admin.email,
        ip_hash: ip_hash,
        salt: salt,
        pin_hash: hash,
        expires_at: expires_at,
        inserted_at: now
      })

    %PinDelivery{
      to: admin.email,
      pin: pin,
      expires_at: expires_at,
      system_name: system.name,
      host: Endpoint.host(ExternalSystem.current(system))
    }
  end

  defp within_limits!(d, tx, system, email, ip_hash) do
    now = Context.now(d)

    count = fn by, value, seconds ->
      d.external_systems.count_pins(tx, by, value, DateTime.add(now, -seconds, :second))
    end

    if count.(:system, system.id, @day) >= @per_system or
         count.(:email, email, @hour) >= @per_email or
         (ip_hash != nil and count.(:ip, ip_hash, @hour) >= @per_ip),
       do: Context.fail!(:rate_limited, "Too many PINs asked for")
  end

  @doc "A secret that nothing prints: it is shown once."
  def wrap(nil), do: nil
  def wrap(secret), do: fn -> secret end
end
