defmodule Tejente.Shared.NetworkPackage.MissingTest do
  use ExUnit.Case, async: true

  import Tejente.Shared.Test.PackageWorld

  alias Tejente.Shared.NetworkPackage.{Reader, Writer}

  defp opened(path) do
    {:ok, package} = Reader.open(path, collections: collections())
    package
  end

  test "NP14 the manifest lists the contents that are missing and why, and a reader gives them back" do
    path = temp("missing.zip")
    {:ok, w} = Writer.create(path, writer_options())
    {:ok, w} = Writer.collection(w, "knowledge.claims", [])
    w = Writer.missing(w, sha("gone"), "retired", ["document_1", "document_2"])
    {:ok, _} = Writer.close(w)

    package = opened(path)

    assert package.manifest.missing == [
             %{sha256: sha("gone"), reason: "retired", documents: ["document_1", "document_2"]}
           ]

    assert Reader.verify(package) == :ok
  end

  test "NP14 a package with nothing missing says nothing of it" do
    assert opened(good_package()).manifest.missing == []
  end

  test "NP14 a small package with thousands of missing contents is written and taken" do
    path = temp("many.zip")
    {:ok, w} = Writer.create(path, writer_options())

    w =
      Enum.reduce(1..5_000, w, fn n, w ->
        Writer.missing(w, sha("#{n}"), "retired", ["document_#{n}"])
      end)

    {:ok, _} = Writer.close(w)
    assert length(opened(path).manifest.missing) == 5_000
  end

  test "NP14 a missing content that is not well said is refused" do
    for extra <- [
          ~s("missing":{}),
          ~s("missing":[{"sha256":"x","reason":"retired","documents":[]}]),
          ~s("missing":[{"sha256":"#{sha("a")}","documents":[]}]),
          ~s("missing":[{"sha256":"#{sha("a")}","reason":"retired","documents":[1]}])
        ] do
      assert Reader.open(zip_of_line("{}\n", extra), collections: collections()) ==
               {:error, {:bad_manifest, "missing"}}
    end
  end

  # what the disk answers once it has no room
  defp full_after(writes) do
    counter = :counters.new(1, [])

    fn io, data ->
      :counters.add(counter, 1, 1)

      if :counters.get(counter, 1) > writes,
        do: {:error, :enospc},
        else: :file.write(io, data)
    end
  end

  test "NP15 a disk with no room is a refusal at whatever point it fills, and abort leaves nothing" do
    for writes <- 0..8 do
      path = temp("full-#{writes}.zip")
      {:ok, w} = Writer.create(path, writer_options(write: full_after(writes)))

      result =
        with {:ok, w} <- Writer.collection(w, "knowledge.claims", [%{"id" => "c1"}]),
             {:ok, w} <- Writer.file(w, sha("hello"), ["hello"]),
             {:ok, manifest} <- Writer.close(w) do
          {:ok, manifest}
        end

      assert result == {:error, {:unwritable, :enospc}} or match?({:ok, _}, result)
      if writes < 5, do: assert(result == {:error, {:unwritable, :enospc}})
      assert Writer.abort(w) == :ok
      refute File.exists?(path)
    end
  end
end
