defmodule TejenteWeb.LocalPath do
  @moduledoc "An address to come back to, as a request carried it: only a path of this application."

  @doc "`path` if it is one, else `default`."
  @spec or_default(term(), default) :: String.t() | default when default: String.t() | nil
  # one `/` and no more at the start, and no backslash nor control character: browsers read those as `//`.
  # `/%09` is a path, but `redirect/2` raises on it
  def or_default("/" <> rest = path, default) do
    if String.starts_with?(rest, "/") or path =~ ~r"[\\\x00-\x1F\x7F]|/%09",
      do: default,
      else: path
  end

  def or_default(_path, default), do: default
end
