defmodule Tejente.Knowledge.Shared.Domain.Ports.FollowMailer do
  @moduledoc """
  The mail of the workflow subscriptions (ADR-125). Called outside any transaction. Implementations put
  neither the address nor the text of a mail in a log or an exception.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @doc "The scope with the configuration of its network read again; `:error` when it cannot be served."
  @callback current(Scope.t()) :: {:ok, Scope.t()} | :error

  @doc "Whether a mail can be sent to this person now."
  @callback status(Scope.t(), recipient :: String.t()) :: :ok | :no_mail | :no_address

  @doc """
  Sends one mail with these items; `:unavailable` when there is no way or no address. An item with `:template`
  (its own title or body) comes alone; `over_limit` says that the mail groups what passed the hourly limit.
  """
  @callback deliver(Scope.t(), recipient :: String.t(), items :: [map()], %{over_limit: boolean()}) ::
              :ok | :unavailable | {:error, term()}
end
