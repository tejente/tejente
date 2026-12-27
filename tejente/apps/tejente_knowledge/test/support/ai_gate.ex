defmodule Tejente.Knowledge.Test.AiGate do
  @moduledoc """
  Stops the AI of one network of a test world, as `OpenRouter` does: the language model and the embedder answer
  the code instead of being asked. With `at:` it stops by itself when that many extractions have been asked for.
  `deps/1` puts the gate in front of the doubles of the world.
  """
  alias Tejente.Knowledge.Shared.Application.Prompts.{ExtractClaims, SuggestLinks}
  alias Tejente.Knowledge.Test.InMemory.Env

  defmodule Llm do
    @moduledoc false
    @behaviour Tejente.Knowledge.Shared.Domain.Ports.StructuredLlm

    alias Tejente.Knowledge.Test.AiGate
    alias Tejente.Knowledge.Test.InMemory.ScriptedLlm

    @impl true
    def generate(scope, request) do
      case AiGate.ask(scope, request) do
        nil -> ScriptedLlm.generate(scope, request)
        code -> {:error, code}
      end
    end
  end

  defmodule Embedder do
    @moduledoc false
    @behaviour Tejente.Knowledge.Shared.Domain.Ports.Embedder

    alias Tejente.Knowledge.Shared.Infrastructure.HashingEmbedder
    alias Tejente.Knowledge.Test.AiGate

    @impl true
    def model(scope), do: HashingEmbedder.model(scope)

    @impl true
    def embed(scope, texts, input) do
      case AiGate.code(scope) do
        nil -> HashingEmbedder.embed(scope, texts, input)
        code -> {:error, code}
      end
    end
  end

  def deps(d), do: %{d | llm: Llm, embedder: Embedder}

  @doc "`opts`: `network` (acme), `at:` the extraction that finds it stopped, or `links: true` for links only."
  def stop(env, code, opts \\ []) do
    network = Keyword.get(opts, :network, "acme")
    gate = %{code: code, at: opts[:at], links: opts[:links] == true, asked: 0}

    Env.update(
      env,
      &Map.update(&1, :ai_gates, %{network => gate}, fn g -> Map.put(g, network, gate) end)
    )
  end

  def lift(env, network \\ "acme"),
    do: Env.update(env, &Map.update(&1, :ai_gates, %{}, fn g -> Map.delete(g, network) end))

  @doc "What the embedder of `scope` is stopped with, if it is."
  def code(scope) do
    case gate(scope) do
      %{at: nil, links: false, code: code} -> code
      %{at: at, asked: asked, code: code} when is_integer(at) and asked >= at -> code
      _ -> nil
    end
  end

  def ask(scope, request) do
    cond do
      request.system == SuggestLinks.system() and match?(%{links: true}, gate(scope)) ->
        gate(scope).code

      request.system == ExtractClaims.system() ->
        count(scope)
        code(scope)

      true ->
        code(scope)
    end
  end

  defp gate(scope),
    do: Env.get(scope.handle, &get_in(&1, [Access.key(:ai_gates, %{}), scope.network_id]))

  defp count(scope) do
    if gate(scope) do
      Env.update(
        scope.handle,
        &update_in(&1, [:ai_gates, scope.network_id, :asked], fn n -> n + 1 end)
      )
    end
  end
end
