defmodule Tejente.Shared.NetworkPackage.MemoryTest do
  # Not async: it measures the memory of the virtual machine.
  use ExUnit.Case, async: false

  import Tejente.Shared.Test.PackageWorld

  alias Tejente.Shared.NetworkPackage.{Reader, Writer}

  @megabyte 1_048_576
  @size 300 * @megabyte
  @ceiling 60 * @megabyte

  # The highest memory of the virtual machine while `fun` runs, over what it was before.
  defp peak(fun) do
    Enum.each(Process.list(), &:erlang.garbage_collect/1)
    before = :erlang.memory(:total)
    sampler = spawn_link(fn -> sample(before) end)
    result = fun.()
    # a sample while what `fun` returned is still referenced
    Process.sleep(10)
    send(sampler, {:stop, self()})

    receive do
      {:peak, peak} -> {result, peak - before}
    after
      5_000 -> flunk("the sampler did not answer")
    end
  end

  defp sample(peak) do
    receive do
      {:stop, from} -> send(from, {:peak, max(peak, :erlang.memory(:total))})
    after
      2 -> sample(max(peak, :erlang.memory(:total)))
    end
  end

  @tag timeout: 300_000
  test "NP8 a file of 300 MB and its lines are written and read without being held in memory" do
    block = :crypto.strong_rand_bytes(@megabyte)
    chunks = Stream.duplicate(block, div(@size, @megabyte))

    digest =
      chunks
      |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
      |> :crypto.hash_final()
      |> Base.encode16(case: :lower)

    rows =
      Stream.map(1..200_000, &%{"id" => "c#{&1}", "text" => String.duplicate("palabra ", 20)})

    path = temp("large.zip")

    {_, written} =
      peak(fn ->
        {:ok, w} = Writer.create(path, writer_options())
        {:ok, w} = Writer.file(w, digest, chunks)
        {:ok, w} = Writer.collection(w, "knowledge.claims", rows)
        {:ok, _} = Writer.close(w)
      end)

    {_, read} =
      peak(fn ->
        {:ok, package} = Reader.open(path, collections: collections())
        :ok = Reader.verify(package)

        {:ok, @size} = Reader.reduce_file(package, digest, 0, &(byte_size(&1) + &2))

        {:ok, 200_000} =
          Reader.reduce_collection(package, "knowledge.claims", 0, fn _, n -> n + 1 end)

        Reader.close(package)
      end)

    # the meter sees a file that is held: without this, a number near zero would prove nothing
    {_, held} =
      peak(fn ->
        held = File.read!(path)
        Process.sleep(20)
        byte_size(held)
      end)

    assert held > @size, "the meter saw #{div(held, @megabyte)} MB of a file held whole"
    assert File.stat!(path).size > @size
    assert written < @ceiling, "writing used #{div(written, @megabyte)} MB"
    assert read < @ceiling, "reading used #{div(read, @megabyte)} MB"
  end
end
