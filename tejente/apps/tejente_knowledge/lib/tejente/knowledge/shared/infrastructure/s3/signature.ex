defmodule Tejente.Knowledge.Shared.Infrastructure.S3.Signature do
  @moduledoc """
  AWS Signature Version 4 of a request to S3 (AD7). A pure function: the secret key goes in and only a
  signature comes out.
  """

  @doc "Lower case hex of the sha256 of `data`: the payload hash S3 signs."
  @spec hash(iodata()) :: String.t()
  def hash(data), do: :sha256 |> :crypto.hash(data) |> hex()

  @doc "The path of an object as it is sent and signed: every byte but the unreserved ones and `/` encoded."
  @spec encode_path(String.t()) :: String.t()
  def encode_path(path), do: URI.encode(path, &(URI.char_unreserved?(&1) or &1 == ?/))

  @doc "A query as it is sent and signed: encoded, sorted, every parameter with its `=`."
  @spec encode_query([{String.t(), String.t()}]) :: String.t()
  def encode_query(query) do
    query
    |> Enum.map(fn {k, v} -> {encode(k), encode(v)} end)
    |> Enum.sort()
    |> Enum.map_join("&", fn {k, v} -> k <> "=" <> v end)
  end

  @doc """
  The `authorization` header. `path` is not encoded yet; `headers` are every header to sign, `host`
  among them.
  """
  @spec authorization(
          %{access_key: String.t(), secret_key: String.t(), region: String.t()},
          String.t(),
          String.t(),
          [{String.t(), String.t()}],
          [{String.t(), String.t()}],
          String.t(),
          DateTime.t()
        ) :: String.t()
  def authorization(credentials, method, path, query, headers, payload_hash, at) do
    timestamp = timestamp(at)
    date = binary_part(timestamp, 0, 8)
    scope = Enum.join([date, credentials.region, "s3", "aws4_request"], "/")

    headers =
      headers
      |> Enum.map(fn {k, v} -> {String.downcase(k), String.trim(v)} end)
      |> Enum.sort()

    signed = Enum.map_join(headers, ";", &elem(&1, 0))

    canonical =
      Enum.join(
        [
          method,
          encode_path(path),
          encode_query(query),
          Enum.map_join(headers, fn {k, v} -> k <> ":" <> v <> "\n" end),
          signed,
          payload_hash
        ],
        "\n"
      )

    to_sign = Enum.join(["AWS4-HMAC-SHA256", timestamp, scope, hash(canonical)], "\n")

    key =
      Enum.reduce(
        [date, credentials.region, "s3", "aws4_request"],
        "AWS4" <> credentials.secret_key,
        &mac(&2, &1)
      )

    "AWS4-HMAC-SHA256 Credential=#{credentials.access_key}/#{scope},SignedHeaders=#{signed}," <>
      "Signature=#{hex(mac(key, to_sign))}"
  end

  @doc "The `x-amz-date` of a moment."
  @spec timestamp(DateTime.t()) :: String.t()
  def timestamp(at), do: Calendar.strftime(at, "%Y%m%dT%H%M%SZ")

  defp encode(value), do: URI.encode(value, &URI.char_unreserved?/1)
  defp mac(key, data), do: :crypto.mac(:hmac, :sha256, key, data)
  defp hex(bytes), do: Base.encode16(bytes, case: :lower)
end
