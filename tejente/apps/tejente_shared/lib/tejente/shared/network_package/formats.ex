defmodule Tejente.Shared.NetworkPackage.Formats do
  @moduledoc """
  The formats of the package this release takes (NP16, NP19, ADR-161): the present one and every earlier one
  that a release of the last two years wrote, each brought to the next by a `Converter`.

  Raising the format (`NetworkPackage.format_version/0`) takes, in the same change: the converter from the one
  before in `converters/0`, its entry in `history/0`, and an example package of the new format
  (`test/fixtures/network_packages` of the web app). An entry says when a release first wrote a later format;
  two years after that date the converter and the example may be removed.
  """
  alias Tejente.Shared.NetworkPackage
  alias Tejente.Shared.NetworkPackage.{Json, Reader, Writer}

  # {format, the date of the release that first wrote a later one}
  @history [{1, nil}]

  def history, do: @history

  @doc "The converters of this release, one for each earlier format taken."
  @spec converters() :: [module()]
  def converters, do: []

  @doc "The oldest format from which `converters` reach `current` with no gap."
  @spec oldest([module()], pos_integer()) :: non_neg_integer()
  def oldest(converters, current \\ NetworkPackage.format_version()) do
    if Enum.any?(converters, &(&1.from() == current - 1)),
      do: oldest(converters, current - 1),
      else: current
  end

  @doc "Every collection a package of any format taken may have; `names` are those of the present one."
  @spec collections([String.t()], [module()]) :: [String.t()]
  def collections(names, converters) do
    converters
    |> Enum.sort_by(& &1.from(), :desc)
    |> Enum.reduce({names, names}, fn converter, {all, of_next} ->
      of_this = converter.previous(of_next)
      {all ++ (of_this -- all), of_this}
    end)
    |> elem(0)
  end

  @doc """
  The package in the present format: `package` itself when it already is, or else written again, a format at a
  time, in `dir`. The reader given is closed then, and the one answered has to be verified as any other. `names`
  are the collections of the present format.

  Options: `to` (the present format) and `limits`.
  """
  @spec upgrade(Reader.t(), Path.t(), [String.t()], [module()], keyword()) ::
          {:ok, Reader.t()} | {:error, NetworkPackage.refusal()}
  def upgrade(%Reader{} = package, dir, names, converters, options \\ []) do
    to = Keyword.get(options, :to, NetworkPackage.format_version())
    from = package.manifest.format_version

    cond do
      from == to ->
        {:ok, package}

      from < oldest(converters, to) ->
        {:error, {:older_format, from}}

      true ->
        job = %{
          dir: dir,
          to: to,
          names: names,
          converters: Map.new(converters, &{&1.from(), &1}),
          limits: Keyword.get(options, :limits, [])
        }

        step(job, package, nil)
    end
  end

  defp step(%{to: to}, %{manifest: %{format_version: to}} = package, _path), do: {:ok, package}

  defp step(job, package, previous) do
    from = package.manifest.format_version
    path = Path.join(job.dir, "format-#{from + 1}.zip")
    converter = job.converters[from]
    result = written(job, package, converter, path)
    Reader.close(package)
    # the one of the step before is not needed any more
    if previous, do: File.rm(previous)

    with :ok <- result,
         {:ok, next} <- reopen(job, path),
         do: step(job, next, path)
  end

  defp reopen(job, path) do
    Reader.open(path,
      collections: collections(job.names, Map.values(job.converters)),
      formats: oldest(Map.values(job.converters), job.to)..job.to,
      limits: job.limits
    )
  end

  defp written(job, package, converter, path) do
    manifest = package.manifest

    {:ok, writer} =
      Writer.create(path,
        network: manifest.network,
        tejente_version: manifest.tejente_version,
        created_at: manifest.created_at,
        format_version: manifest.format_version + 1,
        limits: job.limits
      )

    targets = names_of(job, manifest.format_version + 1)
    spool = Path.join(job.dir, "converting")

    try do
      with {:ok, writer} <- lines(writer, targets, package, converter, spool),
           {:ok, writer} <- files(writer, package, spool),
           writer = Enum.reduce(manifest.missing, writer, &missing/2),
           {:ok, _} <- Writer.close(writer) do
        :ok
      else
        {:error, refusal} ->
          Writer.abort(writer)
          {:error, refusal}
      end
    after
      File.rm(spool)
    end
  end

  # the collections of `format`, going back from those of the present one
  defp names_of(%{to: to, names: names, converters: converters}, format) do
    Enum.reduce((to - 1)..format//-1, names, &converters[&1].previous(&2))
  end

  defp missing(absent, writer),
    do: Writer.missing(writer, absent.sha256, absent.reason, absent.documents)

  # Each collection goes through a file of the workspace, so that nothing is held whole.
  defp lines(writer, targets, package, converter, spool) do
    Enum.reduce_while(targets, {:ok, writer}, fn target, {:ok, writer} ->
      with :ok <- spooled(package, converter, target, spool),
           rows = spool |> File.stream!() |> Stream.map(&JSON.decode!/1),
           {:ok, writer} <- Writer.collection(writer, target, rows) do
        {:cont, {:ok, writer}}
      else
        error -> {:halt, error}
      end
    end)
  end

  defp spooled(package, converter, target, spool) do
    limits = NetworkPackage.limits()

    sources =
      Enum.filter(converter.sources(target), &is_map_key(package.manifest.collections, &1))

    File.open!(spool, [:write, :binary], fn io ->
      Enum.reduce_while(sources, :ok, fn source, :ok ->
        convert = &converted(converter, source, target, &1, io, limits)
        read(package, source, convert)
      end)
    end)
  catch
    {__MODULE__, refusal} -> {:error, refusal}
    _, _ -> {:error, {:not_convertible, converter.from()}}
  end

  defp read(package, source, convert) do
    case Reader.reduce_collection(package, source, :ok, fn line, :ok -> convert.(line) end) do
      {:ok, :ok} -> {:cont, :ok}
      error -> {:halt, error}
    end
  end

  # the limits of a line are checked before it is kept, and again by the writer with its own
  defp converted(converter, source, target, line, io, limits) do
    case converter.line(source, target, line) do
      nil ->
        :ok

      %{} = made ->
        text = JSON.encode!(made)

        if byte_size(text) > limits.max_line_bytes or
             Json.check(text, limits.max_line_values, limits) != :ok,
           do: throw({__MODULE__, {:too_complex, NetworkPackage.collection_path(target)}})

        :ok = IO.binwrite(io, [text, ?\n])
    end
  end

  defp files(writer, package, spool) do
    shas = for "files/" <> sha <- Map.keys(package.manifest.entries), do: sha

    Enum.reduce_while(shas, {:ok, writer}, fn sha, {:ok, writer} ->
      case file(writer, package, sha, spool) do
        {:ok, writer} -> {:cont, {:ok, writer}}
        error -> {:halt, error}
      end
    end)
  end

  defp file(writer, package, sha, spool) do
    copied =
      File.open!(spool, [:write, :binary], fn io ->
        Reader.reduce_file(package, sha, :ok, fn chunk, :ok -> :ok = IO.binwrite(io, chunk) end)
      end)

    with {:ok, :ok} <- copied,
         do: Writer.file(writer, sha, File.stream!(spool, 65_536))
  end
end
