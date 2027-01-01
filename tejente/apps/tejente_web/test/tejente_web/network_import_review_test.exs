defmodule TejenteWeb.NetworkImportReviewTest do
  # What the review of SPRINT-181 found (ADR-158): a cancel that arrives late, a release before this one that
  # boots meanwhile, a network deleted or suspended while it is indexed, the vault and the locks, what is logged
  # and the upload.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Phoenix.ConnTest
  import Plug.Conn
  import TejenteWeb.Test.ImportHelpers
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Forms.Application.{Create, LinkCreate, Publish}
  alias Tejente.Knowledge.Imports.Domain.Fence
  alias Tejente.Knowledge.Shared.Application.PurgeNetwork
  alias Tejente.Knowledge.Shared.Domain.NetworkConfig
  alias Tejente.Knowledge.Shared.Infrastructure.{NetworkStatusSubscriber, Repo}
  alias Tejente.Networks.Networks.Application.{DeleteNetwork, RunImport, SuspendNetwork}
  alias Tejente.NetworksContracts.{NetworkDeleted, NetworkSuspended}
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Composition, NetworkImports}
  alias TejenteWeb.Test.{AuthHelpers, ImportVault}

  @endpoint TejenteWeb.Endpoint

  setup_all do
    real_connections()
    exports!("review")
    vault = use_disk_vault()
    server = start_server()
    source = source_network(server.port, &form!/1)
    %{vault: vault, source: source}
  end

  setup do
    composition = Application.get_env(:tejente_web, Composition, [])

    on_exit(fn ->
      Application.put_env(:tejente_web, Composition, composition)
      Application.delete_env(:tejente_web, ImportVault)
    end)

    %{instance: AuthHelpers.create_user(["instance_admin"]), copy: unique("rev")}
  end

  # a published form with an open link
  defp form!(network) do
    d = Composition.scheduled_deps(network)
    fields = [%{key: "name", label: "Full name", type: :short_text, required: true}]
    cmd = %{request_id: unique("r"), area: "projects", name: "Ask us", fields: fields}
    {:ok, %{form_id: form}} = Create.run(d, "boss", cmd)
    {:ok, _} = Publish.run(d, "boss", %{request_id: unique("r"), id: form})
    link = %{request_id: unique("r"), id: form, name: "Website"}
    {:ok, %{token: token}} = LinkCreate.run(d, "boss", link)
    Process.put(:link_token, token.())
    Application.put_env(:tejente_web, :review_link_token, token.())
  end

  defp hooked_vault(hook) do
    composition = Application.get_env(:tejente_web, Composition, [])
    Application.put_env(:tejente_web, Composition, Keyword.put(composition, :vault, ImportVault))
    Application.put_env(:tejente_web, ImportVault, hook)
  end

  defp at(step, fun) do
    fn
      ^step -> fun.()
      _ -> :ok
    end
  end

  defp status(network),
    do: rows("SELECT status FROM knowledge.network_status WHERE network_id = $1", [network])

  defp steps(instance, source, copy) do
    test = self()
    queued(instance.actor, source.package, copy)
    run(step: &send(test, {:step, &1}))

    Stream.repeatedly(fn ->
      receive do
        {:step, name} -> name
      after
        0 -> nil
      end
    end)
    |> Enum.take_while(& &1)
    |> Enum.uniq()
  end

  # -- cancel --------------------------------------------------------------------------------

  test "NI9 a cancel at any step either stops the import, leaving nothing, or is refused",
       %{instance: instance, source: source, vault: vault, copy: copy} do
    names = steps(instance, source, copy <> "-names")
    assert "opened" in names and "checked" in names

    for name <- names do
      copy = unique("cancel")
      job = queued(instance.actor, source.package, copy)

      run(
        step:
          at(name, fn -> Process.put(:cancel, NetworkImports.cancel(instance.actor, job.id)) end)
      )

      job = job!(instance.actor, job)

      case Process.delete(:cancel) do
        {:ok, _} ->
          assert {name, job.state, job.upload_removed} == {name, :cancelled, true}
          assert_nothing_left(copy, vault)
          assert files(vault, "_upload_" <> job.id) == []

        {:error, {:invalid_transition, _}} ->
          assert {name, job.state} == {name, :done}
      end
    end
  end

  # -- a release before this one -------------------------------------------------------------

  # what the release before this one does at boot (`Boot.ensure_network_status!` and `purge_deleted_networks`): it
  # takes the reserved row of `networks` for a deleted network, writes that with its own statement and purges
  # what it then reads as deleted
  defp old_release_boots(network) do
    rows(
      "INSERT INTO knowledge.network_status (network_id, status, updated_at) VALUES ($1, 'deleted', now()) " <>
        "ON CONFLICT (network_id) DO UPDATE SET status = 'deleted', updated_at = now()",
      [network]
    )

    deps = NetworkStatusSubscriber.deps(network)
    old = rows("SELECT status FROM knowledge.network_status WHERE network_id = $1", [network])

    if old == [["deleted"]] and deps.network_data.any?(deps.scope),
      do: :ok = PurgeNetwork.run(deps)
  end

  test "NI9 a release before this one that boots while an import writes changes nothing of it",
       %{instance: instance, source: source} do
    for name <- ["knowledge.claims", "knowledge.cases", "knowledge.files"] do
      copy = unique("boot")
      job = queued(instance.actor, source.package, copy)

      run(step: at(name, fn -> old_release_boots(copy) end))

      job = job!(instance.actor, job)
      assert {name, job.state, job.failure} == {name, :done, nil}

      assert rows(
               "SELECT status, importing_job FROM knowledge.network_status WHERE network_id = $1",
               [
                 copy
               ]
             ) == [["active", nil]]
    end
  end

  test "NI9 this release records the delete of a network whose import is not closed in knowledge",
       %{copy: copy} do
    rows(
      "INSERT INTO knowledge.network_status (network_id, status, importing_job, importing_epoch, updated_at) " <>
        "VALUES ($1, 'suspended', 'imp', 1, now())",
      [copy]
    )

    :ok = NetworkStatusSubscriber.handle(%NetworkDeleted{network_id: copy})

    assert rows(
             "SELECT status, importing_job FROM knowledge.network_status WHERE network_id = $1",
             [
               copy
             ]
           ) == [["deleted", nil]]
  end

  test "NI9 an import whose rows are not all there never opens",
       %{instance: instance, source: source, vault: vault, copy: copy} do
    job = queued(instance.actor, source.package, copy)

    run(
      step:
        at("knowledge.files", fn ->
          rows("DELETE FROM knowledge.cases WHERE network_id = $1", [copy])
        end)
    )

    job = job!(instance.actor, job)
    assert {job.state, job.failure} == {:failed, "incomplete"}
    assert_nothing_left(copy, vault)
  end

  # -- deleted or suspended while indexing ----------------------------------------------------

  defp dies_while_indexing(instance, source, copy, change) do
    job = queued(instance.actor, source.package, copy)

    assert catch_throw(
             run(
               step:
                 at("indexing", fn ->
                   change.()
                   throw(:dies)
                 end)
             )
           ) == :dies

    expire_leases()
    run()
    job!(instance.actor, job)
  end

  test "NI9 a network suspended while it is indexed stays suspended",
       %{instance: instance, source: source, copy: copy} do
    job =
      dies_while_indexing(instance, source, copy, fn ->
        actor = Actor.user("root", ~w(networks.network.suspend))
        {:ok, _} = SuspendNetwork.run(%{actor: actor, id: copy})
        :ok = NetworkStatusSubscriber.handle(%NetworkSuspended{network_id: copy})
      end)

    assert job.state == :done
    assert status(copy) == [["suspended"]]
    assert {:ok, _, :suspended} = Composition.load_config(copy)
  end

  test "NI9 a network deleted while it is indexed stays deleted",
       %{instance: instance, source: source, copy: copy} do
    job =
      dies_while_indexing(instance, source, copy, fn ->
        actor = Actor.user("root", ~w(networks.network.delete))
        {:ok, _} = DeleteNetwork.run(%{actor: actor, id: copy})
        :ok = NetworkStatusSubscriber.handle(%NetworkDeleted{network_id: copy})
      end)

    assert {job.state, job.failure} == {:failed, "network_deleted"}
    assert status(copy) == [["deleted"]]
  end

  test "NI12 an indexing that keeps failing is given up and said, and the network stays",
       %{instance: instance, source: source, copy: copy} do
    job = queued(instance.actor, source.package, copy)

    for _ <- 1..8 do
      try do
        run(step: at("indexing", fn -> raise "no index" end))
      rescue
        RuntimeError -> :ok
      end

      expire_leases()
    end

    job = job!(instance.actor, job)
    assert {job.state, job.detail} == {:done, "indexing_failed"}
    assert {:ok, _, :active} = Composition.load_config(copy)
    assert {"knowledge.cases", 1} in left(copy)

    # searches and whoami do not say for ever that it is being indexed
    assert indexing(copy) == "failed"

    # and the instance administrator, nobody else, can have it tried again
    assert {:error, _} = NetworkImports.reindex(nil, job.id)
    assert {:ok, %{state: :activated}} = NetworkImports.reindex(instance.actor, job.id)
    run()
    assert {job!(instance.actor, job).state, indexing(copy)} == {:done, nil}
    assert {:error, _} = NetworkImports.reindex(instance.actor, job.id)
  end

  defp indexing(network) do
    d = Composition.scheduled_deps(network)
    d.network_status.indexing(d.scope)
  end

  # -- a server that is no longer the holder --------------------------------------------------

  test "NI9 a heartbeat that fails does not end the import", %{
    instance: instance,
    source: source,
    copy: copy
  } do
    job = queued(instance.actor, source.package, copy)
    test = self()

    renew = fn _job ->
      send(test, :beat)
      raise "the database is away"
    end

    {server, ref} =
      spawn_monitor(fn ->
        run(
          heartbeat_ms: 5,
          renew: renew,
          step: at("checked", fn -> Process.sleep(100) end)
        )
      end)

    assert_receive {:DOWN, ^ref, :process, ^server, reason}, 30_000
    assert reason == :normal
    assert_received :beat
    assert job!(instance.actor, job).state == :done
  end

  test "NI9 a purge that is still removing contents holds back the one that takes over", %{
    copy: copy
  } do
    d = Composition.deps(copy, %NetworkConfig{})
    first = %Fence{job: unique("job"), epoch: 1}
    second = %{first | epoch: 2}
    :ok = d.import_data.reserve(d.scope, first)
    test = self()

    old =
      Task.async(fn ->
        d.import_data.destroy(d.scope, first, fn -> :ok end, fn ->
          send(test, :removing)

          receive do
            :go -> :ok
          end
        end)
      end)

    assert_receive :removing, 5_000

    new =
      Task.async(fn ->
        :ok = d.import_data.take(d.scope, second)

        d.import_data.destroy(d.scope, second, fn -> :ok end, fn ->
          send(test, :removing_again)
          :ok
        end)
      end)

    # the id is not free for another import while anyone removes what is under it
    refute_receive :removing_again, 300
    send(old.pid, :go)
    assert Task.await(old) == :lost
    assert_receive :removing_again, 5_000
    assert Task.await(new) == :ok
    assert status(copy) == []
  end

  test "NI3 asking the database for the types of the rows writes none of them to the log", %{
    copy: copy
  } do
    level = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: level) end)
    d = Composition.deps(copy, %NetworkConfig{})
    secret = "Zebracorn#{System.unique_integer([:positive])}"

    claim_fragment = %{
      "network_id" => copy,
      "claim_id" => "claim_a",
      "fragment_id" => "fragment_a",
      "excerpt" => secret
    }

    entry = %{"network_id" => copy, "actor_id" => String.downcase(secret)}

    log =
      capture_log(fn ->
        d.import_data.check(copy, "knowledge.claim_fragments", [claim_fragment])
        RunImport.check(copy, %{"networks.reserved_actors" => [entry]})
      end)

    refute String.downcase(log) =~ String.downcase(secret)
  end

  # -- the vault and the locks ----------------------------------------------------------------

  # whether the row that fences `network` is free, asked from another connection
  defp free?(network) do
    Task.async(fn ->
      {:ok, free} =
        Repo.transaction(fn ->
          sql = "SELECT 1 FROM knowledge.network_status WHERE network_id = $1 FOR UPDATE NOWAIT"

          sql |> Repo.query([network]) |> or_rollback()
        end)
        |> case do
          {:ok, _} -> {:ok, true}
          {:error, :locked} -> {:ok, false}
        end

      free
    end)
    |> Task.await(30_000)
  end

  defp or_rollback({:ok, _}), do: true
  defp or_rollback({:error, _}), do: Repo.rollback(:locked)

  test "NI8 the vault of a failed import is purged with no lock held, while its id is still taken",
       %{instance: instance, source: source, vault: vault, copy: copy} do
    test = self()

    hooked_vault(fn
      {:purge, %{network_id: ^copy}} ->
        send(test, {:purge, Repo.in_transaction?(), free?(copy), status(copy)})

      _ ->
        :ok
    end)

    queued(instance.actor, source.package, copy)
    run(step: at("knowledge.files", fn -> raise "injected" end))

    assert_received {:purge, false, true, [[_]]}
    assert_nothing_left(copy, vault)
  end

  test "NI8 a server that dies between the parts of a purge leaves what another one ends",
       %{instance: instance, source: source, vault: vault} do
    for point <- [:purge, :purged] do
      copy = unique("dies")

      hooked_vault(fn
        {^point, %{network_id: ^copy}} ->
          if Process.get({:died, copy}),
            do: :ok,
            else: throw({:dies, Process.put({:died, copy}, true)})

        _ ->
          :ok
      end)

      job = queued(instance.actor, source.package, copy)

      assert {:dies, _} =
               catch_throw(run(step: at("knowledge.files", fn -> raise "injected" end)))

      assert status(copy) != []
      expire_leases()
      run()
      assert job!(instance.actor, job).state == :failed
      assert_nothing_left(copy, vault)
    end
  end

  # -- what is logged -------------------------------------------------------------------------

  test "NI3 a failure is logged with no argument of what was being read",
       %{instance: instance, source: source, copy: copy} do
    queued(instance.actor, source.package, copy)

    log =
      capture_log(fn ->
        run(
          step:
            at("checked", fn ->
              value = %{email: "ana@example.com", text: "the price is 12"}
              String.upcase(Function.identity(value))
            end)
        )
      end)

    assert log =~ "FunctionClauseError"
    assert log =~ "network_imports"
    refute log =~ "ana@example.com"
    refute log =~ "the price is 12"
  end

  # -- the upload -----------------------------------------------------------------------------

  defp old_uploads,
    do:
      rows(
        "UPDATE networks.network_imports SET inserted_at = now() - interval '2 days', " <>
          "updated_at = now() - interval '2 days' WHERE state = 'uploading'"
      )

  test "NI14 an upload is abandoned a day after its last part, not after its start",
       %{instance: instance} do
    size = 8 * 1_048_576 + 10
    {:ok, job} = NetworkImports.start(instance.actor, %{request_id: unique("up"), size: size})
    old_uploads()
    :ok = NetworkImports.put_part(instance.actor, job.id, 2, "0123456789")
    run()
    assert job!(instance.actor, job).state == :uploading

    old_uploads()
    run()
    assert %{state: :cancelled, upload_removed: true} = job!(instance.actor, job)
  end

  test "NI14 a part that crosses a cancel leaves nothing behind",
       %{instance: instance, vault: vault} do
    {:ok, job} = NetworkImports.start(instance.actor, %{request_id: unique("up"), size: 10})

    hooked_vault(fn
      {:stage_close, _} -> {:ok, _} = NetworkImports.cancel(instance.actor, job.id)
      _ -> :ok
    end)

    assert {:error, {:invalid_transition, :cancelled}} =
             NetworkImports.put_part(instance.actor, job.id, 1, "0123456789")

    run()
    assert files(vault, "_upload_" <> job.id) == []
  end

  test "NI14 a submit that crosses the cleanup of an abandoned upload is refused",
       %{instance: instance} do
    job = upload(instance.actor, "0123456789")
    old_uploads()
    test = self()

    hooked_vault(fn
      {:stage_drop, _} ->
        send(test, {:submit, NetworkImports.submit(instance.actor, job.id, %{email: email()})})

      _ ->
        :ok
    end)

    run()
    assert_received {:submit, {:error, _}}
    assert job!(instance.actor, job).state == :cancelled
  end

  # -- the public links ------------------------------------------------------------------------

  test "NI2 an open link of a form answers as for no link while it imports",
       %{instance: instance, source: source, copy: copy} do
    token = Application.fetch_env!(:tejente_web, :review_link_token)

    open = fn network ->
      build_conn()
      |> put_req_header("content-type", "application/json")
      |> put_req_header("accept-language", "en")
      |> post("/f/open", JSON.encode!(%{network: network, token: token}))
      |> then(&{&1.status, String.contains?(&1.resp_body, "Full name")})
    end

    assert open.(source.network) == {200, true}
    test = self()
    queued(instance.actor, source.package, copy)

    run(
      step:
        at("knowledge.files", fn ->
          # a link does not travel: one is put there, as if it did
          rows(
            """
            INSERT INTO knowledge.form_links (network_id, id, form_id, token_hash, data)
            SELECT $2, id, form_id, token_hash, data FROM knowledge.form_links WHERE network_id = $1
            """,
            [source.network, copy]
          )

          send(test, {:open, open.(copy)})
        end)
    )

    # as a network that is not there
    assert_received {:open, answer}
    assert answer == open.(unique("nowhere"))
    assert {_, false} = answer
  end

  # -- memory --------------------------------------------------------------------------------

  @rows 200_000

  # the most the machine held above where it started while `fun` ran
  defp peak(fun) do
    Enum.each(Process.list(), &:erlang.garbage_collect/1)
    test = self()
    start = :erlang.memory(:total)

    sampler =
      spawn_link(fn ->
        Stream.repeatedly(fn -> :erlang.memory(:total) end)
        |> Enum.reduce_while(start, fn sample, most ->
          receive do
            :stop -> {:halt, send(test, {:peak, max(sample, most) - start})}
          after
            20 -> {:cont, max(sample, most)}
          end
        end)
      end)

    fun.()
    send(sampler, :stop)

    receive do
      {:peak, bytes} -> bytes
    end
  end

  @tag timeout: 120_000
  test "NI14 the check of a package of 200000 rows keeps its memory bounded",
       %{instance: instance, source: source, copy: copy} do
    many = fn
      "knowledge.events", [line | _] = lines ->
        added =
          Stream.map(1..@rows, fn n ->
            %{line | "id" => "event_many_#{n}"}
          end)

        Stream.concat(lines, added)

      _, lines ->
        lines
    end

    job = queued(instance.actor, tampered(source.package, many), copy)
    test = self()

    # stopped once everything is checked: what is written after is read in batches of 200 lines
    checked =
      at("checked", fn ->
        send(test, :checked)
        NetworkImports.cancel(instance.actor, job.id)
      end)

    bytes = peak(fn -> run(step: checked) end)
    assert_received :checked
    IO.puts("peak of the check of #{@rows} rows: #{div(bytes, 1024)} KiB")
    assert bytes < 64 * 1_048_576
    assert left(copy) == []
  end
end
