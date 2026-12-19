defmodule TejenteWeb.HealthCheckController do
  @moduledoc "R8: GET /health-check — checks every outbox (and so every context database)."
  use TejenteWeb, :controller
  alias Tejente.EventBus.Admin

  def show(conn, _params) do
    checks =
      Map.new(
        Admin.outboxes(),
        &{inspect(&1), Admin.health(&1) == :ok}
      )

    status = if Enum.all?(checks, fn {_, ok} -> ok end), do: :ok, else: :service_unavailable

    conn |> put_status(status) |> json(%{status: status, outboxes: checks})
  end
end
