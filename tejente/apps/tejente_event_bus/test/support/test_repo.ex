defmodule Tejente.EventBus.TestRepo do
  @moduledoc "Repo used only by the event_bus test suite."
  use Ecto.Repo, otp_app: :tejente_event_bus, adapter: Ecto.Adapters.Postgres
end
