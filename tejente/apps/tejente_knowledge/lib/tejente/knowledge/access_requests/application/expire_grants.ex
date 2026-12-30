defmodule Tejente.Knowledge.AccessRequests.Application.ExpireGrants do
  @moduledoc """
  AR7, periodic process `access_expiry`: closes the record of the grants whose end passed and tells who had
  them. The access was already closed by the clock (AR5); this changes nothing about who reads what.
  """
  alias Tejente.Knowledge.AccessRequests.Application.Support
  alias Tejente.Knowledge.AccessRequests.Domain.{AccessGrant, AccessRequest}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  @spec run(Deps.t()) :: {:ok, %{expired: [String.t()]}}
  def run(%Deps{} = d) do
    now = Context.now(d)

    {d, ended} = Deps.deciding(d, &ended(&1, now))
    {:ok, %{expired: Enum.flat_map(ended, &close(d, &1))}}
  end

  defp ended(d, now) do
    d.access_requests.list_grants(d.scope, %{states: [:active]})
    |> Enum.filter(&AccessGrant.ended?(&1, now))
  end

  defp close(d, grant) do
    ctx = Context.new(d, %{id: "system", kind: :system, roles: []})

    d.uow.in_area(d.scope, grant.area, fn tx ->
      current = d.access_requests.get_grant(tx, grant.id)

      if AccessGrant.ended?(current, Context.now(d)) do
        closed = AccessGrant.expire(current, "system", Context.now(d))
        :ok = d.access_requests.save_grant(tx, closed)
        request = d.access_requests.get_request(tx, closed.request)
        expired = AccessRequest.expire(request, "system", Context.now(d))
        :ok = d.access_requests.save_request(tx, expired)
        Support.emit(ctx, tx, "AccessExpired", expired, %{grant: closed.id})

        Support.tell(
          ctx,
          tx,
          expired,
          "Your access to #{expired.area} (#{expired.id}) ended on " <>
            DateTime.to_iso8601(closed.until)
        )

        [closed.id]
      else
        []
      end
    end)
  end
end
