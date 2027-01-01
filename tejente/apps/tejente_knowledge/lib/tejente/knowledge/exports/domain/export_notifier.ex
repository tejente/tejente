defmodule Tejente.Knowledge.Exports.Domain.ExportNotifier do
  @moduledoc """
  Tells the other administrators of a network that a whole export was asked for (EX11), without its content.
  It blocks nothing and never raises.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Shared.Actor

  @doc "`actor` asked, as the member `actor_id`."
  @callback requested(Scope.t(), Actor.t(), actor_id :: String.t()) :: :ok
end
