defmodule Tejente.Knowledge.VaultBlocksTest do
  # CU20: the disk vault seals in blocks and still opens what the single-block format stored.
  # Like AdaptersTest it owns the DiskVault configuration of the node while it runs.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.DiskVault

  @legacy_dir Path.expand("../../fixtures/vault_v1", __DIR__)
  @legacy_key "tejente-vault-fixture-key-32by!!"
  @legacy_ref "vault_fb5de2e924c9bd38e6cca2cdf6e22476cbc6a85ea44b414296b0ce39d1003f93"

  # What the fixture holds: written by the single-block code (SPRINT-073), before blocks existed.
  defp legacy_content,
    do: for(i <- 0..2999, into: <<>>, do: <<rem(i * 7 + div(i, 256), 256)>>) <> "end of fixture"

  defp configure(dir, key) do
    previous = Application.get_env(:tejente_knowledge, DiskVault)
    Application.put_env(:tejente_knowledge, DiskVault, dir: dir, key: key)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_knowledge, DiskVault, previous),
        else: Application.delete_env(:tejente_knowledge, DiskVault)
    end)
  end

  test "CU20 a file written by the single-block format opens byte for byte" do
    # a copy: opening must never write into the committed fixture
    dir = Path.join(System.tmp_dir!(), "vault-legacy-#{System.unique_integer([:positive])}")
    File.cp_r!(@legacy_dir, dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    configure(dir, @legacy_key)

    scope = Scope.new("fixture-net")
    assert %{content: content, meta: meta} = DiskVault.get(scope, @legacy_ref)
    assert content == legacy_content()
    assert meta.name == "fixture.bin"
    assert meta.fingerprint == "sha256:" <> String.replace_prefix(@legacy_ref, "vault_", "")
    assert byte_size(content) == 3014
  end
end
