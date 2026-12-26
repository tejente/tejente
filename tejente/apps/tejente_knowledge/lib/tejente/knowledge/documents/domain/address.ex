defmodule Tejente.Knowledge.Documents.Domain.Address do
  @moduledoc """
  CU27 (ADR-094): which addresses a link in custody may hold. Pure: it never resolves, requests or
  completes an address; it only says whether the text is one that may be kept and shared.

  Admitted: `https`, `http` and application links (`scheme://...`, `mailto:`). Refused: an empty one, one with a
  control character or a space, one over 2000 characters, one without a scheme, the schemes that run or
  embed content (`javascript`, `data`, `file`, `vbscript`, `blob`), one with a user or password, and `http` or
  `https` without a host.
  """

  @max 2000
  @refused ~w(javascript data file vbscript blob)
  @scheme ~r/\A([A-Za-z][A-Za-z0-9+.\-]*):/

  @type reason ::
          :empty
          | :control
          | :too_long
          | :no_scheme
          | :scheme_not_allowed
          | :credentials
          | :no_host

  @doc "The longest address kept, in characters."
  @spec max_length() :: pos_integer()
  def max_length, do: @max

  @doc "`{:ok, address}` (as written) or `{:error, reason}`."
  @spec check(term()) :: {:ok, String.t()} | {:error, reason()}
  def check(address) when not is_binary(address) or address == "", do: {:error, :empty}

  def check(address) do
    cond do
      Regex.match?(~r/[\p{C}\p{Z}]/u, address) -> {:error, :control}
      String.length(address) > @max -> {:error, :too_long}
      true -> scheme(address)
    end
  end

  defp scheme(address) do
    case Regex.run(@scheme, address) do
      [_, scheme] -> by_scheme(String.downcase(scheme), address)
      nil -> {:error, :no_scheme}
    end
  end

  defp by_scheme(scheme, _address) when scheme in @refused, do: {:error, :scheme_not_allowed}

  defp by_scheme(scheme, address) do
    uri = URI.parse(address)

    cond do
      uri.userinfo not in [nil, ""] -> {:error, :credentials}
      scheme in ~w(http https) and uri.host in [nil, ""] -> {:error, :no_host}
      true -> {:ok, address}
    end
  end

  @doc "What to tell whoever sent a refused address."
  @spec message(reason()) :: String.t()
  def message(:empty), do: "The address is empty"

  def message(:control),
    do: "The address has a space or a control character: send it as one piece, without them"

  def message(:too_long), do: "The address has more than #{@max} characters"

  def message(:no_scheme),
    do: "The address needs a scheme, such as https:// or an application link such as obsidian://"

  def message(:scheme_not_allowed),
    do:
      "That address scheme is not kept: javascript:, data:, file:, vbscript: and blob: are refused. " <>
        "Use https, http or an application link"

  def message(:credentials),
    do:
      "The address carries a user or password: remove them, an address is not a place for secrets"

  def message(:no_host), do: "The address has no host, e.g. https://example.com/page"
end
