defmodule Tejente.Knowledge.Shared.Domain.FileTypes do
  @moduledoc "The media type of a file that the sender did not name (ADR-099)."

  @generic [nil, "", "application/octet-stream"]

  @doc """
  `media_type`, or, when it is empty or generic, the one of `types` whose extension ends `name`.
  `types` is `[{media_type, extension}]`, as a reader lists them.
  """
  @spec resolve([{String.t(), String.t()}], String.t() | nil, String.t() | nil) ::
          String.t() | nil
  def resolve(types, media_type, name) when media_type in @generic do
    extension = String.downcase(Path.extname(name || ""))

    case List.keyfind(types, extension, 1) do
      {found, _} -> found
      nil -> media_type
    end
  end

  def resolve(_types, media_type, _name), do: media_type

  @doc "Whether a file of this type can be shown as text."
  @spec text?(String.t() | nil) :: boolean()
  def text?(media_type), do: is_binary(media_type) and String.starts_with?(media_type, "text/")
end
