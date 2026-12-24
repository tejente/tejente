defmodule Tejente.Networks.Networks.Domain.RegistrationConditions do
  @moduledoc """
  Port: what the instance still lacks to take strangers in (OR2): `:mail`, to check their address, and `:legal`,
  the published terms and privacy policy. Both belong to the web, so the adapter is in the composition root.
  """
  @callback missing() :: [:mail | :legal]
end
