defmodule TejenteWeb.Test.ConnCase do
  @moduledoc "Connection/LiveView tests with every context repo sandboxed."
  use ExUnit.CaseTemplate

  using do
    quote do
      @endpoint TejenteWeb.Endpoint

      use TejenteWeb, :verified_routes

      import Plug.Conn
      import Phoenix.ConnTest
      import Phoenix.LiveViewTest
      import TejenteWeb.Test.ConnCase
      import TejenteWeb.Test, only: [drain_all: 0]
      # hex:conn_case_imports
      import TejenteWeb.Test.AuthHelpers
    end
  end

  setup tags do
    # LiveView processes need the connections: use shared mode (async: false).
    for repo <- TejenteWeb.Test.repos() do
      pid = Ecto.Adapters.SQL.Sandbox.start_owner!(repo, shared: not tags[:async])
      on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
    end

    # registered last, so it runs first: a mail leaving a request still reads the database (ML9)
    unless tags[:async], do: on_exit(&drain_mail/0)

    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end

  defp drain_mail(tries \\ 500) do
    if tries > 0 and Process.whereis(TejenteWeb.MailTasks) != nil and
         Task.Supervisor.children(TejenteWeb.MailTasks) != [] do
      Process.sleep(10)
      drain_mail(tries - 1)
    end
  end
end
