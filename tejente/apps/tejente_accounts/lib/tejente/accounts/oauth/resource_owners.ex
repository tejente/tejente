defmodule Tejente.Accounts.OAuth.ResourceOwners do
  @moduledoc false
  # Spike: the person who authorizes is found by e-mail; no password flow exists.
  @behaviour Boruta.Oauth.ResourceOwners
  alias Boruta.Oauth.ResourceOwner

  @impl true
  def get_by(username: email), do: {:ok, %ResourceOwner{sub: email, username: email}}
  def get_by(sub: sub), do: {:ok, %ResourceOwner{sub: sub, username: sub}}

  @impl true
  def check_password(_owner, _password), do: {:error, "no password login"}

  @impl true
  def authorized_scopes(_owner), do: []
end
