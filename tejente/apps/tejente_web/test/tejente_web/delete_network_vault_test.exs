defmodule TejenteWeb.DeleteNetworkVaultTest do
  # TN10: `NetworkDeleted` delivered to a release with the files on disk, as `config/runtime.exs` wires it, on
  # a real folder. It changes the environment of the node.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, NetworkStatusSubscriber}
  alias Tejente.NetworksContracts.NetworkDeleted
  alias TejenteWeb.Test.VaultStart

  @meta %{
    name: "a.txt",
    media_type: "text/plain",
    area: "building",
    visibility: "internal",
    retain_until: nil
  }
  @upload "upload-0123456789"

  setup do
    dir = Path.join(System.tmp_dir!(), "tn10-#{System.unique_integer([:positive])}")
    config = VaultStart.read(%{"TEJENTE_VAULT_DIR" => dir})

    previous =
      for key <- [DiskVault, :vault], do: {key, Application.fetch_env(:tejente_knowledge, key)}

    on_exit(fn ->
      for {key, value} <- previous do
        case value do
          {:ok, value} -> Application.put_env(:tejente_knowledge, key, value)
          :error -> Application.delete_env(:tejente_knowledge, key)
        end
      end

      File.rm_rf!(dir)
    end)

    # only what the release configures: a key it leaves unset stays unset
    for key <- [DiskVault, :vault] do
      case Keyword.fetch(config[:tejente_knowledge], key) do
        {:ok, value} -> Application.put_env(:tejente_knowledge, key, value)
        :error -> Application.delete_env(:tejente_knowledge, key)
      end
    end

    keep("gone")
    keep("kept")
    %{dir: dir}
  end

  # a file of the network, and an upload of it with one part received
  defp keep(network) do
    scope = Scope.new(network)
    {:ok, _} = DiskVault.put(scope, "a file of #{network}", @meta)
    {:ok, part} = DiskVault.stage_open(scope, @upload, 1)
    {:ok, part} = DiskVault.stage_write(part, "a part of #{network}")
    {:ok, _} = DiskVault.stage_close(part)
  end

  # every file under `folder`, hidden ones too, with its bytes
  defp files(folder) do
    for path <- Path.wildcard(Path.join(folder, "**"), match_dot: true),
        File.regular?(path),
        into: %{},
        do: {Path.relative_to(path, folder), File.read!(path)}
  end

  defp deliver, do: NetworkStatusSubscriber.handle(%NetworkDeleted{network_id: "gone"})

  test "TN10 deleting a network removes its folder, parts included, and no other", %{dir: dir} do
    assert Map.has_key?(files(Path.join(dir, "gone")), ".stage/#{@upload}/1.part")
    kept = files(Path.join(dir, "kept"))
    assert map_size(kept) == 3

    assert :ok = deliver()

    refute File.exists?(Path.join(dir, "gone"))
    assert File.ls!(dir) == ["kept"]
    assert files(Path.join(dir, "kept")) == kept

    # delivered again: at least once
    assert :ok = deliver()
    assert files(Path.join(dir, "kept")) == kept
  end

  # made to fail with a linked `.stage`, which is refused whoever runs the tests (permissions do not stop root)
  test "TN10 a purge that fails is raised, so the delivery is tried again", %{dir: dir} do
    stage = Path.join([dir, "gone", ".stage"])
    aside = Path.join(dir, "aside")
    File.rename!(stage, aside)
    File.ln_s!(aside, stage)

    assert_raise RuntimeError, ~r/is a symbolic link/, &deliver/0

    File.rm!(stage)
    File.rename!(aside, stage)
    assert :ok = deliver()
    refute File.exists?(Path.join(dir, "gone"))
  end
end
