defmodule Tejente.Knowledge.Shared.Application.CheckNetworkAiKey do
  @moduledoc """
  AIK2: tests a key a network wants to pay its AI with, before it is saved: that it is valid and is not a
  management key, and one minimal call to each configured model. It calls an external service, so it runs outside
  any transaction. `input`: `ai` (the probe), `network`, `actor` (who asks, for the meter), `secret` (a function
  that gives the key) and `judge?` (whether the installation judges answers with a model).

  An adapter that raises is a failure with no detail: an exception may carry a request, and a request carries the
  key.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @spec run(map()) :: :ok | {:error, {atom(), atom()}}
  def run(%{ai: ai, network: network, actor: actor, secret: secret} = input) do
    models = [:embedding, :llm] ++ if(input[:judge?], do: [:judge], else: [])
    ai.check_key(Scope.new(network, nil, %{actor: actor}), secret, models)
  rescue
    _ -> {:error, {:key, :failed}}
  catch
    _, _ -> {:error, {:key, :failed}}
  end
end
