defmodule TejenteWeb.Test.ReportClock do
  @moduledoc """
  A fixed «now» for the AI cost reports: midday in the middle of a month, so what a test records two
  hours ago is «today» and three days ago is still this month, whenever the suite runs.
  """
  @behaviour Tejente.Shared.Clock

  @now ~U[2026-12-15 12:00:00Z]

  @impl true
  def utc_now, do: @now

  @doc "Makes the reports read this clock until the test ends (modules with `async: false`)."
  def freeze do
    Application.put_env(:tejente_knowledge, :report_clock, __MODULE__)
    ExUnit.Callbacks.on_exit(fn -> Application.delete_env(:tejente_knowledge, :report_clock) end)
  end
end
