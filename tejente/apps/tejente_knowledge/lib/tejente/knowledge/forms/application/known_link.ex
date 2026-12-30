defmodule Tejente.Knowledge.Forms.Application.KnownLink do
  @moduledoc """
  Whether the network has a link with that token, whatever its state (FM79): the one thing asked before
  anything else of the network is read, so that a request with a token that is nobody's costs as little as it
  can. It gives no authority: `OpenByLink` and `SubmitByLink` decide what a link allows. It needs only the
  `scope` of the network and `forms` of the deps.
  """
  alias Tejente.Knowledge.Forms.Domain.FormLink
  alias Tejente.Knowledge.Shared.Application.Deps

  @spec run(Deps.t(), term()) :: boolean()
  def run(%Deps{} = d, token) do
    # whatever was given is looked for, so that a malformed token costs as an unknown one
    given = if is_binary(token), do: token, else: ""
    d.forms.find_link(d.scope, FormLink.hash_token(given)) != nil
  end
end
