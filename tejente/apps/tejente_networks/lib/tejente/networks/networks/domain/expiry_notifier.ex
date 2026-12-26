defmodule Tejente.Networks.Networks.Domain.ExpiryNotifier do
  @moduledoc """
  Port: tells the administrators of a network that it is going to be deleted (OR13). Their addresses and the mail
  belong to others, so the adapter is in the composition root. `:ok` when it reached at least one of them.
  """
  @type notice :: %{
          network: String.t(),
          name: String.t(),
          user_ids: [String.t()],
          ends_at: DateTime.t(),
          kind: :week | :day
        }

  @callback notify(notice()) :: :ok | :error
end
