defmodule Tejente.Knowledge.DiskVaultPurgeTest do
  # TN10, AD1: purging a network removes a whole folder for good, so it may only be the folder of that
  # network. It changes the configuration of the vault.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.DiskVault

  setup do
    base = Path.join(System.tmp_dir!(), "purge-#{System.unique_integer([:positive])}")
    root = Path.join(base, "vault")
    previous = Application.fetch_env(:tejente_knowledge, DiskVault)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:tejente_knowledge, DiskVault, value)
        :error -> Application.delete_env(:tejente_knowledge, DiskVault)
      end

      File.rm_rf!(base)
    end)

    configure(root)

    for file <- ["acme/f", "acme/.stage/u/1.part", "globex/f"], do: write(Path.join(root, file))
    write(Path.join(base, "outside"))
    %{base: base, root: root}
  end

  defp configure(dir),
    do:
      Application.put_env(:tejente_knowledge, DiskVault,
        dir: dir,
        key: :binary.copy(<<1>>, 32)
      )

  defp write(path) do
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, "x")
  end

  # Links are listed with what they point at and not followed: one of them points at its own folder. An entry
  # that cannot be read raises, where a wildcard would leave it out.
  defp tree(path) do
    case File.lstat!(path).type do
      :directory ->
        [path | path |> File.ls!() |> Enum.sort() |> Enum.flat_map(&tree(Path.join(path, &1)))]

      :symlink ->
        [{path, File.read_link!(path)}]

      _file ->
        [path]
    end
  end

  # a struct made by hand: `Scope.new/1` refuses some of these, an event does not
  defp scope(id), do: %Scope{network_id: id}

  test "TN10 an odd network id removes nothing", %{base: base} do
    before = tree(base)

    for id <-
          ["", ".", "..", "../outside", "acme/..", "acme/../globex", "/acme", "acme/", "a*"] ++
            ["acme\n", nil] do
      assert_raise ArgumentError, fn -> DiskVault.purge(scope(id)) end
      assert tree(base) == before, "purging #{inspect(id)} removed something"
    end
  end

  test "TN10 with no vault directory nothing is removed", %{base: base} do
    before = tree(base)

    for dir <- [nil, ""] do
      configure(dir)
      assert_raise ArgumentError, fn -> DiskVault.purge(scope("acme")) end
    end

    assert tree(base) == before
  end

  test "TN10 a network folder that is a link is left and said", %{base: base, root: root} do
    for {name, target} <- [other: "globex", up: ".", away: "../outside_folder"] do
      write(Path.join(base, "outside_folder/f"))
      link = Path.join(root, to_string(name))
      File.ln_s!(target, link)
      before = tree(base)

      error = assert_raise RuntimeError, fn -> DiskVault.purge(scope(to_string(name))) end
      assert error.message =~ "is a symbolic link"
      assert error.message =~ ~s(read "Files of a deleted network" in docs/FILE_UPLOADS.md)
      assert tree(base) == before
    end
  end

  test "TN10 a .stage that is a link is left and said, with what it points at", %{
    base: base,
    root: root
  } do
    File.rm_rf!(Path.join(root, "acme/.stage"))
    write(Path.join(base, "parts/u/1.part"))
    File.ln_s!(Path.join(base, "parts"), Path.join(root, "acme/.stage"))
    before = tree(base)

    error = assert_raise RuntimeError, fn -> DiskVault.purge(scope("acme")) end
    assert error.message =~ "is a symbolic link"
    assert tree(base) == before
  end

  test "TN10 a link inside the folder of a network is not followed", %{base: base, root: root} do
    File.ln_s!(Path.join(root, "globex"), Path.join(root, "acme/link"))
    File.ln_s!(Path.join(base, "outside"), Path.join(root, "acme/.stage/u/link"))

    assert :ok = DiskVault.purge(scope("acme"))

    refute File.exists?(Path.join(root, "acme"))
    assert File.read!(Path.join(root, "globex/f")) == "x"
    assert File.read!(Path.join(base, "outside")) == "x"
  end

  test "TN10 a vault directory reached through a link is purged", %{base: base, root: root} do
    link = Path.join(base, "linked_vault")
    File.ln_s!(root, link)
    configure(link)

    assert :ok = DiskVault.purge(scope("acme"))

    assert File.ls!(root) == ["globex"]
  end
end
