defmodule TejenteWeb.OpenLink do
  @moduledoc """
  The address of an open link of a form (FM60, ADR-153): the network and the token go after `#`, which no
  browser sends, so no server log, proxy or referrer holds them.
  """
  alias TejenteWeb.SignedLinks

  @spec address(String.t(), String.t()) :: String.t()
  def address(network, token), do: "#{SignedLinks.base()}/f##{network}.#{token}"
end
