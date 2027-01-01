defmodule Tejente.Networks.Networks.Application.Permissions do
  @moduledoc "Network lifecycle: only the instance admin (TN6), who also opens and closes registration (OR1)."
  use Tejente.Shared.Permissions,
      ~w(networks.network.create networks.network.suspend networks.network.resume networks.network.export networks.network.delete networks.network.list networks.network.import networks.network.require_ai_key networks.registration.manage)
end
