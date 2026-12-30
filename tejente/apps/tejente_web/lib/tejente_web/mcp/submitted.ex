defmodule TejenteWeb.Mcp.Submitted do
  @moduledoc """
  The address of the page of a submission, added to what `work get` and `case-get` say of the form a case
  came by (FM47), only when the reader is told which submission it is.
  """
  use TejenteWeb, :verified_routes

  def address(%{form: %{submission_id: id} = form} = result, network) do
    address = url(~p"/n/#{network}/submissions/#{id}")
    %{result | form: Map.put(form, :address, address)}
  end

  def address(result, _network), do: result
end
