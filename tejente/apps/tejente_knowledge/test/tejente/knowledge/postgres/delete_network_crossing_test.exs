defmodule Tejente.Knowledge.Postgres.DeleteNetworkCrossingTest do
  # TN10: a write under way when its network is deleted leaves no file of it, on disk or on S3. The delete
  # is the real one (the subscriber and its purge), run just before or just after the content is stored.
  # Async false: it owns the vault configuration.
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Fixture, only: [req: 0, areas: 0]

  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.Documents.Application.{CompleteUpload, Deposit}
  alias Tejente.Knowledge.Ingest.Application.Ingest

  alias Tejente.Knowledge.Shared.Infrastructure.{
    DiskVault,
    NetworkStatusSubscriber,
    Repo,
    S3,
    S3Vault
  }

  alias Tejente.Knowledge.Test.{Postgres, S3Server, ScriptedVault}
  alias Tejente.NetworksContracts.NetworkDeleted

  @moduletag :postgres

  @content "The roof was checked."
  @upload "u" <> String.duplicate("g", 30)

  defmodule DeletingUnitOfWork do
    # the real one, after running once what the test left
    alias Tejente.Knowledge.Shared.Infrastructure.EctoUnitOfWork

    def in_area(scope, area, work), do: in_areas(scope, [area], work)

    def in_areas(scope, areas, work) do
      if delete = Process.delete(__MODULE__), do: delete.()
      EctoUnitOfWork.in_areas(scope, areas, work)
    end
  end

  setup_all do: Postgres.real_connections()

  setup do
    dir = Path.join(System.tmp_dir!(), "vault-cross-#{System.unique_integer([:positive])}")
    previous = Application.get_env(:tejente_knowledge, DiskVault)
    previous_s3 = Application.get_env(:tejente_knowledge, S3Vault)
    Application.put_env(:tejente_knowledge, DiskVault, dir: dir, key: :binary.copy(<<6>>, 32))

    on_exit(fn ->
      File.rm_rf!(dir)
      restore(DiskVault, previous)
      restore(S3Vault, previous_s3)
    end)

    rule = %{file_type: "txt", keep: "P1Y", visibility: "internal"}

    areas =
      Enum.map(areas(), fn
        %{id: "projects"} = a -> %{a | policy: %{a.policy | retention: [rule]}}
        a -> a
      end)

    w = Postgres.world(areas: areas)
    %{d: %{w.d | vault: DiskVault}, network: Path.join(dir, "acme")}
  end

  defp restore(key, nil), do: Application.delete_env(:tejente_knowledge, key)
  defp restore(key, value), do: Application.put_env(:tejente_knowledge, key, value)

  defp delete(d),
    do: :ok = NetworkStatusSubscriber.handle(%NetworkDeleted{network_id: "acme"}, d)

  # the delete arrives just before the first store of the content, just after it, or just before the
  # transaction of its record
  defp crossing(d, :before) do
    ScriptedVault.script(d,
      fail: [1],
      down: fn store ->
        delete(d)
        store.()
      end
    )
  end

  defp crossing(d, :after), do: ScriptedVault.script(d, after_put: %{1 => fn _ -> delete(d) end})

  defp crossing(d, :at_record) do
    Process.put(DeletingUnitOfWork, fn -> delete(d) end)
    %{d | uow: DeletingUnitOfWork}
  end

  defp file, do: %{content: @content, name: "report.txt", media_type: "text/plain"}
  defp sha, do: "sha256:" <> Base.encode16(:crypto.hash(:sha256, @content), case: :lower)

  defp writes do
    [
      deposit: fn d ->
        Deposit.run(d, "pedro", %{request_id: req(), area: "projects", title: "R", file: file()})
      end,
      "ingest keeping": fn d ->
        Ingest.run(d, "pedro", %{
          request_id: req(),
          area: "projects",
          extract: false,
          source: %{location: "drive://report.txt", file: file()}
        })
      end,
      ingest: fn d ->
        Ingest.run(d, "pedro", %{
          request_id: req(),
          area: "projects",
          source: %{location: "drive://report.txt", file: file()}
        })
      end,
      propose: fn d ->
        Propose.run(d, "marta", %{
          request_id: req(),
          type: :new,
          area: "projects",
          text: "The roof was checked",
          source: %{location: "drive://report.txt", file: file()}
        })
      end,
      completion: fn d ->
        CompleteUpload.run(d, "pedro", %{
          request_id: "upload:" <> req(),
          upload: @upload,
          area: "projects",
          title: "R",
          name: "report.txt",
          media_type: "text/plain",
          size: byte_size(@content),
          sha256: sha(),
          part_size: byte_size(@content)
        })
      end
    ]
  end

  defp stage(d) do
    {:ok, handle} = d.vault.stage_open(d.scope, @upload, 1)
    {:ok, handle} = d.vault.stage_write(handle, @content)
    {:ok, _} = d.vault.stage_close(handle)
  end

  # rows of the network a write could leave
  defp rows do
    for table <- ~w(documents claims import_jobs events vault_files vault_parts vault_uploads),
        %{rows: [[count]]} =
          Repo.query!("SELECT count(*) FROM knowledge.#{table} WHERE network_id = 'acme'", []),
        count > 0,
        do: {table, count}
  end

  defp again(d) do
    Postgres.empty!()
    d
  end

  test "TN10 a write that crosses the delete of its network leaves nothing on disk", %{
    d: d,
    network: network
  } do
    left =
      for {name, write} <- writes(), moment <- [:before, :after, :at_record] do
        d = again(d)
        if name == :completion, do: stage(d)
        answer = write.(crossing(d, moment))

        left = {File.exists?(network), rows()}
        File.rm_rf!(network)
        {name, moment, match?({:error, _}, answer), left}
      end

    assert Enum.reject(left, &match?({_, _, true, {false, []}}, &1)) == []
  end

  @tag :s3
  test "TN10 a write that crosses the delete of its network leaves no object on S3", %{d: d} do
    config = S3Server.config()
    S3Server.ready!(config)
    Application.put_env(:tejente_knowledge, S3Vault, s3: config)
    d = %{d | vault: S3Vault}

    left =
      for {name, write} <- writes(), moment <- [:before, :after, :at_record] do
        d = again(d)
        if name == :completion, do: stage(d)
        answer = write.(crossing(d, moment))

        :ok = S3Vault.remove_pending(DateTime.add(DateTime.utc_now(), 86_400))
        {:ok, objects} = S3.list(config, config.prefix)
        for object <- objects, do: :ok = S3.delete(config, object)
        {name, moment, match?({:error, _}, answer), {objects, rows()}}
      end

    assert Enum.reject(left, &match?({_, _, true, {[], []}}, &1)) == []
  end
end
