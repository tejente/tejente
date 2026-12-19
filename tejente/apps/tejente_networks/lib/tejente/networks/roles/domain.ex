defmodule Tejente.Networks.Roles.Domain do
  @moduledoc "The role catalog of a network (RO1): the named domain roles people hold and areas answer to."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Networks.Shared.Domain, Tejente.NetworksContracts],
    exports: :all
end
