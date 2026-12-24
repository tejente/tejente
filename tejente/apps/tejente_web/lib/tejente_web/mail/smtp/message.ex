defmodule TejenteWeb.Mail.Smtp.Message do
  @moduledoc """
  The message of the SMTP adapter (ML3): headers and a `multipart/alternative` body with the text and the HTML
  in UTF-8, in base64. Nothing that comes from outside can add a header: addresses with anything but the
  characters of an address are refused, and the control characters of a name or a subject become spaces.
  """

  @address ~r/\A[A-Za-z0-9.!#$%&'*+\/=?^_`{|}~-]+@[A-Za-z0-9.-]+\z/
  # what a header line can carry of a name or a subject before it must be encoded
  @plain_limit 60

  @doc "Whether it is an address the adapter sends to or from."
  @spec address?(term()) :: boolean()
  def address?(address),
    do: is_binary(address) and byte_size(address) <= 254 and Regex.match?(@address, address)

  @doc "The name, if any, and the address of a sender: `a@b.c` or `Name <a@b.c>`."
  @spec sender(term()) :: {:ok, {String.t() | nil, String.t()}} | :error
  def sender(from) when is_binary(from) do
    {name, address} =
      case Regex.run(~r/\A(.*)<([^<>]*)>[ \t]*\z/s, from) do
        [_, name, address] -> {name, address}
        nil -> {"", from}
      end

    name = name |> clean() |> String.trim() |> unquoted()

    if address?(address),
      do: {:ok, {if(name == "", do: nil, else: name), address}},
      else: :error
  end

  def sender(_), do: :error

  @doc "The message from `sender` (as `sender/1` answers it), ready for `DATA`."
  @spec build(TejenteWeb.Mail.message(), {String.t() | nil, String.t()}, DateTime.t()) :: iodata()
  def build(%{to: to, subject: subject, text: text, html: html}, {name, address}, now) do
    boundary = "tejente-" <> token()
    [_, domain] = String.split(address, "@")

    [
      header("From", from_value(name, address)),
      header("To", to),
      header("Subject", words(clean(subject))),
      header("Date", Calendar.strftime(now, "%a, %d %b %Y %H:%M:%S +0000")),
      header("Message-ID", "<#{token()}@#{domain}>"),
      header("MIME-Version", "1.0"),
      header("Content-Type", "multipart/alternative;\r\n boundary=\"#{boundary}\""),
      "\r\n",
      part(boundary, "text/plain", text),
      part(boundary, "text/html", html),
      "--",
      boundary,
      "--"
    ]
  end

  defp header(name, value), do: [name, ": ", value, "\r\n"]

  defp part(boundary, type, content) do
    [
      "--",
      boundary,
      "\r\nContent-Type: #{type}; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\n",
      content |> String.replace(~r/\r\n|\r|\n/, "\r\n") |> Base.encode64() |> lines(),
      "\r\n"
    ]
  end

  defp lines(<<line::binary-size(76), rest::binary>>) when rest != "",
    do: [line, "\r\n" | lines(rest)]

  defp lines(rest), do: [rest]

  defp from_value(nil, address), do: address

  defp from_value(name, address) do
    if plain?(name),
      do: ["\"", String.replace(name, ["\\", "\""], &("\\" <> &1)), "\" <", address, ">"],
      else: [words(name), "\r\n <", address, ">"]
  end

  # as it is when it is short and ASCII, otherwise in RFC 2047 words of at most 75 characters, folded
  defp words(value) do
    if plain?(value) do
      value
    else
      value
      |> String.codepoints()
      |> chunk(39)
      |> Enum.map_join("\r\n ", &("=?UTF-8?B?" <> Base.encode64(&1) <> "?="))
    end
  end

  defp plain?(value),
    do:
      byte_size(value) <= @plain_limit and Regex.match?(~r/\A[\x20-\x7e]*\z/, value) and
        not String.contains?(value, "=?")

  # in pieces of at most `bytes` bytes, never splitting a character
  defp chunk(codepoints, bytes) do
    Enum.chunk_while(
      codepoints,
      "",
      fn char, chunk ->
        if byte_size(chunk) + byte_size(char) > bytes,
          do: {:cont, chunk, char},
          else: {:cont, chunk <> char}
      end,
      fn chunk -> {:cont, chunk, ""} end
    )
  end

  # line breaks and the other control characters, and the separators of Unicode
  defp clean(value),
    do: String.replace(to_string(value), ~r/[\x{0}-\x{1f}\x{7f}-\x{9f}\x{2028}\x{2029}]+/u, " ")

  defp unquoted("\"" <> rest = name) do
    if String.ends_with?(rest, "\""),
      do: rest |> String.slice(0..-2//1) |> String.replace(~r/\\(.)/, "\\1"),
      else: name
  end

  defp unquoted(name), do: name

  defp token, do: Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false)
end
