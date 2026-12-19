defmodule Tejente.Networks.Settings.Application.Permissions do
  @moduledoc """
  Configuring the areas of a network (ADR-035). The capability is the ceiling an API key must carry to try;
  the real gate is the `admin` flag of the membership, read on every call by `NetworkAdmin`. It is implicit
  for every authenticated user, so a key can be given it, and the domain refuses anyone who is not an admin
  of that network.
  """
  use Tejente.Shared.Permissions, ~w(networks.area.manage)
end
