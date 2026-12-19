defmodule TejenteWeb.Test.WebHelpers do
  @moduledoc "Seeds a network through the core, as its members, for the LiveView tests (the same code as production)."

  alias Tejente.Knowledge.Claims.Application.Propose
  alias TejenteWeb.Composition
  alias TejenteWeb.Test.McpHelpers

  @areas [
    %{
      "id" => "projects",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "forbiddenData" => ["email"]}
    },
    %{"id" => "rules", "owner" => "role:partner", "policy" => %{"level" => "reviewed"}}
  ]

  def areas, do: @areas

  @doc """
  Real vault and reader for documents, for the rest of the test module. Call from `setup`; the
  settings are put back when the test ends.
  """
  def with_vault do
    dir =
      Path.join(
        System.tmp_dir!(),
        "tejente-web-vault-" <> Base.encode16(:crypto.strong_rand_bytes(4))
      )

    Application.put_env(:tejente_knowledge, Tejente.Knowledge.Shared.Infrastructure.DiskVault,
      dir: dir,
      key: :binary.copy(<<3>>, 32)
    )

    Application.put_env(:tejente_web, TejenteWeb.Composition,
      vault: Tejente.Knowledge.Shared.Infrastructure.DiskVault,
      reader: Tejente.Knowledge.Shared.Infrastructure.TextReader
    )

    ExUnit.Callbacks.on_exit(fn ->
      File.rm_rf!(dir)

      Application.delete_env(
        :tejente_knowledge,
        Tejente.Knowledge.Shared.Infrastructure.DiskVault
      )

      Application.delete_env(:tejente_web, TejenteWeb.Composition)
    end)
  end

  @doc """
  A network `id` with `marta` (partner, owner of every area) and a logged-in `conn` for a member
  `ana` with `ana_roles`. Returns `%{conn:, network:, user:}`.
  """
  def network_with_members(conn, id, ana_roles \\ []) do
    network = McpHelpers.create_network(id, @areas)
    marta = TejenteWeb.Test.AuthHelpers.create_user()
    McpHelpers.add_member(network, marta, "marta", ["role:partner"])
    Process.put({__MODULE__, :users, id}, %{"marta" => marta})
    {conn, ana} = TejenteWeb.Test.AuthHelpers.log_in(conn)
    McpHelpers.add_member(network, ana, "ana", ana_roles)
    %{conn: conn, network: network, user: ana}
  end

  @doc "A browser conn logged in as the user behind `actor` (one made by `network_with_members/3`)."
  def owner_conn(network, actor) do
    user = Process.get({__MODULE__, :users, network})[actor]

    Phoenix.ConnTest.init_test_session(Phoenix.ConnTest.build_conn(), %{
      "user_token" => user.token
    })
  end

  def deps(network) do
    {:ok, config, _} = Composition.load_config(network)
    Composition.deps(network, config)
  end

  @doc "Proposes as `actor`; in an open area it is published at once. Returns the result map."
  def propose(network, actor, area, text, extra \\ %{}) do
    cmd =
      Map.merge(
        %{
          request_id: "seed-" <> text,
          type: :new,
          area: area,
          text: text,
          source: %{location: "drive://seed", excerpt: text}
        },
        extra
      )

    {:ok, result} = Propose.run(deps(network), actor, cmd)
    result
  end
end
