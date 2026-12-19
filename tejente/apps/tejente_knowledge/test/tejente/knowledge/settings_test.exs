defmodule Tejente.Knowledge.SettingsTest do
  # The environment settings (ID4). There is no `TEJENTE_DATABASE_URL`
  # nor `TEJENTE_CONFIG` (the repo and the network settings are in the database now), and no stdio
  # transport (`TEJENTE_TRANSPORT`, `TEJENTE_ACTOR`): the server is Phoenix.
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Shared.Infrastructure.Settings

  @env %{
    "OPENROUTER_API_KEY" => "k",
    "TEJENTE_VAULT_DIR" => "/tmp/vault",
    "TEJENTE_VAULT_KEY" => Base.encode64(:binary.copy(<<1>>, 32))
  }

  defp read!(changes \\ %{}) do
    {:ok, settings} = @env |> Map.merge(changes) |> Settings.read()
    settings
  end

  defp error(changes),
    do: @env |> Map.merge(changes) |> Settings.read() |> then(fn {:error, m} -> m end)

  test "ID4 has defaults for both models and serves HTTP on the local machine only" do
    assert %{
             open_router: %{
               embedding_model: "perplexity/pplx-embed-v1-0.6b",
               llm_model: "anthropic/claude-haiku-5.5",
               zero_retention: true
             },
             http: %{host: "127.0.0.1", port: 3333}
           } = read!()
  end

  test "ID4 takes both models from the environment; an empty LLM turns it off" do
    assert %{open_router: %{embedding_model: "a/b", llm_model: "c/d"}} =
             read!(%{"TEJENTE_EMBEDDING_MODEL" => "a/b", "TEJENTE_LLM_MODEL" => "c/d"})

    assert read!(%{"TEJENTE_LLM_MODEL" => ""}).open_router.llm_model == nil
  end

  test "GP7 the answer judge model is liquid/d1.3 unless set; an empty one turns the judge off" do
    assert read!(%{}).open_router.judge_model == "liquid/d1.3"
    assert read!(%{"TEJENTE_JUDGE_MODEL" => "a/b"}).open_router.judge_model == "a/b"
    assert read!(%{"TEJENTE_JUDGE_MODEL" => ""}).open_router.judge_model == nil
  end

  test "ID4 takes the thresholds from the environment, and warns about a model they were not measured with" do
    assert %{thresholds: %{answer: 0.42, duplicate: 0.87}, uncalibrated: false} = read!()
    assert read!(%{"TEJENTE_EMBEDDING_MODEL" => "a/b"}).uncalibrated

    assert %{thresholds: %{answer: 0.7, update: 0.75}, uncalibrated: false} =
             read!(%{"TEJENTE_EMBEDDING_MODEL" => "a/b", "TEJENTE_ANSWER_THRESHOLD" => "0.7"})

    assert error(%{"TEJENTE_UPDATE_THRESHOLD" => "75"}) =~ "TEJENTE_UPDATE_THRESHOLD"
  end

  test "HO7 the handoff limit is 30 an hour unless set, and an invalid value never turns it off" do
    assert read!().handoff_limit_per_hour == 30
    assert read!(%{"TEJENTE_HANDOFF_LIMIT_PER_HOUR" => ""}).handoff_limit_per_hour == 30
    assert read!(%{"TEJENTE_HANDOFF_LIMIT_PER_HOUR" => "5"}).handoff_limit_per_hour == 5

    for bad <- ["0", "-3", "abc", "2.5", "10x"] do
      assert error(%{"TEJENTE_HANDOFF_LIMIT_PER_HOUR" => bad}) =~ "TEJENTE_HANDOFF_LIMIT_PER_HOUR"
    end
  end

  test "ID4 names the missing variable" do
    assert error(%{"OPENROUTER_API_KEY" => ""}) =~ "OPENROUTER_API_KEY"
    assert error(%{"TEJENTE_VAULT_KEY" => "c2hvcnQ="}) =~ "32 random bytes"
    assert error(%{"TEJENTE_WEBHOOK_URL" => "ftp://x"}) =~ "http(s)"
  end
end
