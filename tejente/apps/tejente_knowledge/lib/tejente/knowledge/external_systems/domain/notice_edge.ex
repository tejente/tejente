defmodule Tejente.Knowledge.ExternalSystems.Domain.NoticeEdge do
  @moduledoc """
  What a notice needs from the edge (ADR-142), which the knowledge of a network does not hold: the name of
  the network, the names of its members and the address of the page of a case. Names only, never an e-mail
  address.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @callback network(Scope.t()) :: %{id: String.t(), name: String.t()}

  @doc "Actor id to the name shown, for who has one."
  @callback names(Scope.t()) :: %{String.t() => String.t()}

  @doc "Where the server answers, without a trailing slash: the links of a phase start here."
  @callback base_url(Scope.t()) :: String.t()

  @callback case_link(Scope.t(), case_id :: String.t()) :: String.t()
end
