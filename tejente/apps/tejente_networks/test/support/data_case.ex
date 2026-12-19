defmodule Tejente.Networks.Test.DataCase do
  @moduledoc "Tests touching the Networks repo. Each test runs in a sandboxed transaction."
  use ExUnit.CaseTemplate

  alias Tejente.Networks.Shared.Infrastructure.Repo

  using do
    quote do
      alias Tejente.Networks.Shared.Infrastructure.Repo
      import Tejente.Networks.Test.DataCase
    end
  end

  setup tags do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: not tags[:async])
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
    :ok
  end
end
