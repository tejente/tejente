defmodule Tejente.Networks.Networks.Domain.PackageRows do
  @moduledoc """
  The rows of `networks` that travel with a network (NP3), as the lines of a package and all from one snapshot.
  A member's line has no account; whose account each one is comes apart, for the e-mail to be put in.
  """

  @callback collections() :: [String.t()]

  @callback read(network_id :: String.t()) :: %{
              collections: [{String.t(), [map()]}],
              accounts: %{(actor_id :: String.t()) => user_id :: String.t()}
            }
end
