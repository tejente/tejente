defmodule TejenteWeb.Test.NetworkAiKeyHelpers do
  @moduledoc """
  OpenRouter in tests, wired as in production: every request reaches the test as `{:openrouter, path, key}`, so a
  test sees which key paid it.
  """
  alias Tejente.Knowledge.Shared.Infrastructure
  alias Tejente.Knowledge.Shared.Infrastructure.OpenRouter
  alias Tejente.Networks.Settings.Application.SaveNetworkAiKey
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Composition, NetworkAiKey}

  @instance "sk-or-v1-of-the-instance"

  def instance_key, do: @instance

  @doc "`answer.(path)` is `{status, json}`; what there was comes back when the test ends."
  def openrouter(answer \\ &good/1) do
    test = self()

    respond = fn url, headers ->
      path = String.replace_prefix(url, "https://openrouter.ai/api/v1", "")
      {_, "Bearer " <> key} = List.keyfind(headers, "authorization", 0)
      send(test, {:openrouter, path, key})
      {status, json} = answer.(path)
      {:ok, status, JSON.encode!(json)}
    end

    put(:tejente_knowledge, OpenRouter,
      api_key: @instance,
      embedding_model: "a/embed",
      llm_model: "a/chat",
      usage_log: nil,
      retry_delay: 1,
      network_key: {NetworkAiKey, :load},
      network_key_result: {NetworkAiKey, :record},
      post: fn url, headers, _body -> respond.(url, headers) end,
      get: respond
    )

    put(
      :tejente_web,
      Composition,
      Keyword.merge(Application.get_env(:tejente_web, Composition, []),
        embedder: Infrastructure.OpenRouterEmbedder,
        ai_probe: Infrastructure.OpenRouterProbe
      )
    )
  end

  @doc "What OpenRouter answers when all is well."
  def good("/key"), do: {200, %{data: %{is_management_key: false}}}

  def good("/embeddings") do
    size = Application.fetch_env!(:tejente_knowledge, :embedding_dimensions)
    {200, %{data: [%{index: 0, embedding: List.duplicate(1.0, size)}]}}
  end

  def good(_), do: {200, %{choices: [%{message: %{content: "{}"}, finish_reason: "stop"}]}}

  @doc "Refuses `path` with `status`; the rest is well."
  def refuse(path, status) do
    fn
      ^path -> {status, %{error: %{message: "text of the provider"}}}
      other -> good(other)
    end
  end

  @doc "Saves a key for `network` as its administrator `user`, with no test."
  def own_key(network, user, key) do
    :ok =
      SaveNetworkAiKey.run(%{
        actor: Actor.user(user.id, []),
        network: network,
        secret: key,
        test: fn _ -> :ok end
      })
  end

  defp put(app, key, value) do
    unless Process.get({__MODULE__, key}) do
      Process.put({__MODULE__, key}, true)
      previous = Application.get_env(app, key)
      ExUnit.Callbacks.on_exit(fn -> restore(app, key, previous) end)
    end

    Application.put_env(app, key, value)
  end

  defp restore(app, key, nil), do: Application.delete_env(app, key)
  defp restore(app, key, previous), do: Application.put_env(app, key, previous)
end
