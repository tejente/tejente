defmodule TejenteWeb.UnsubscribeToken do
  @moduledoc """
  The token of the link that stops the mails of one workflow subscription (WF53, ADR-125): signed with the
  endpoint's secret and a salt of its own, so no other token of this server is taken for it. It names the
  network and the subscription and nothing else, and has no end of its own: it works while the subscription
  lives. It travels after `#` and in the body of a post, where `token` is filtered from the logs.
  """
  alias TejenteWeb.{Endpoint, SignedLinks}

  @salt "workflow unsubscribe"

  @spec sign(String.t(), String.t()) :: String.t()
  def sign(network, subscription_id),
    do: Phoenix.Token.sign(Endpoint, @salt, %{network: network, subscription: subscription_id})

  @spec verify(term()) :: {:ok, %{network: String.t(), subscription: String.t()}} | :error
  def verify(token) when is_binary(token) do
    case Phoenix.Token.verify(Endpoint, @salt, token, max_age: :infinity) do
      {:ok, %{network: _, subscription: _} = claims} -> {:ok, claims}
      _ -> :error
    end
  end

  def verify(_token), do: :error

  @doc "The link of the mail."
  @spec url(String.t(), String.t()) :: String.t()
  def url(network, subscription_id),
    do: SignedLinks.base() <> "/unsubscribe#" <> sign(network, subscription_id)
end
