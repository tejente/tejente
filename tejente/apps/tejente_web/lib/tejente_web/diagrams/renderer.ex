defmodule TejenteWeb.Diagrams.Renderer do
  @moduledoc """
  SVG to PNG with `resvg` (ADR-090): in memory, with the committed fonts only, under the pixel cap and the
  limit of renders at a time. Nothing is written to disk.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias TejenteWeb.Diagrams.{Font, Limiter}

  # what a client can still show: 8000 on a side, 16 million pixels
  @max_side 8_000
  @max_pixels 16_000_000

  def max_side, do: @max_side
  def max_pixels, do: @max_pixels
  def font_options, do: Font.options()

  @doc """
  The PNG of a sheet: `%{svg, width, height}` and optionally `zoom` (1.0 without it). `{:error, ...}` above
  the cap or when both places stay taken.
  """
  @spec render(map()) :: {:ok, binary()} | {:error, DomainError.t()}
  def render(%{svg: svg, width: width, height: height} = sheet) do
    zoom = Map.get(sheet, :zoom, 1.0)
    {wide, high} = {width * zoom, height * zoom}

    if wide > @max_side or high > @max_side or wide * high > @max_pixels do
      {:error, DomainError.new(:too_large, "This picture is too large to draw")}
    else
      Limiter.run(fn -> draw(svg, zoom) end)
    end
  end

  # An SVG of ours holds no reference to a file; the resources directory is one that does not exist.
  defp draw(svg, zoom) do
    options = [
      fontdb: Font.database(),
      font_family: "Archivo",
      resources_dir: "/nonexistent",
      zoom: zoom
    ]

    case Resvg.svg_string_to_png_binary(svg, options) do
      {:ok, png} -> {:ok, png}
      {:error, reason} -> raise "resvg could not draw the picture: #{reason}"
    end
  end
end
