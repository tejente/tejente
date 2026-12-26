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

  test "ID5 takes the size of the vectors from the environment and refuses what is not a size" do
    assert read!().embedding_dimensions == 1024
    assert read!(%{"TEJENTE_EMBEDDING_DIMENSIONS" => ""}).embedding_dimensions == 1024
    assert read!(%{"TEJENTE_EMBEDDING_DIMENSIONS" => "1536"}).embedding_dimensions == 1536

    for bad <- ["0", "-1", "abc", "10x"] do
      assert error(%{"TEJENTE_EMBEDDING_DIMENSIONS" => bad}) =~ "TEJENTE_EMBEDDING_DIMENSIONS"
    end
  end

  test "ID6 takes the tuning of search and import from the environment, and leaves out what is not set" do
    assert Settings.tuning(%{}) == {[], []}
    assert Settings.tuning(%{"TEJENTE_CLAIM_QUESTIONS" => " "}) == {[], []}

    {values, []} =
      Settings.tuning(%{
        "TEJENTE_CLAIM_QUESTIONS" => "5",
        "TEJENTE_INDEX_ALIASES" => "false",
        "TEJENTE_ALIAS_EXCERPT" => "true",
        "TEJENTE_QUESTIONS_INLINE" => "never",
        "TEJENTE_GAP_CROSSCHECK" => "false",
        "TEJENTE_SUGGEST_LINKS" => "document",
        "TEJENTE_LINK_THRESHOLD" => "0.8",
        "TEJENTE_MAX_LINKS_PER_CLAIM" => "2"
      })

    assert Map.new(values) == %{
             claim_questions: 5,
             index_aliases: false,
             alias_excerpt: true,
             questions_inline: :never,
             gap_crosscheck: false,
             suggest_links: :document,
             link_threshold: 0.8,
             max_links_per_claim: 2
           }
  end

  test "ID6 a wrong tuning value keeps the default and is warned about by name, never by value" do
    for {name, bad} <- [
          {"TEJENTE_CLAIM_QUESTIONS", "abc"},
          {"TEJENTE_CLAIM_QUESTIONS", "-1"},
          {"TEJENTE_INDEX_ALIASES", "yes"},
          {"TEJENTE_ALIAS_EXCERPT", "nope"},
          {"TEJENTE_QUESTIONS_INLINE", "sometimes"},
          {"TEJENTE_GAP_CROSSCHECK", "yes"},
          {"TEJENTE_SUGGEST_LINKS", "foo"},
          {"TEJENTE_LINK_THRESHOLD", "0"},
          {"TEJENTE_LINK_THRESHOLD", "1.5"},
          {"TEJENTE_MAX_LINKS_PER_CLAIM", "0"}
        ] do
      assert {[], [warning]} = Settings.tuning(%{name => bad})
      assert warning =~ name
      assert warning =~ "default"
      refute warning =~ ~s("#{bad}")
    end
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

  test "CU10 the custody limits and link lifetimes have defaults, the ones of the core" do
    assert {:ok,
            %{
              default_bytes: 25_000_000,
              max_bytes: 25_000_000,
              upload_link_seconds: 1800,
              download_link_seconds: 900,
              chunk_bytes: 25_000_000,
              concurrent_transfers: 2,
              chunked_link_seconds: 7200
            }} = Settings.custody(%{})

    assert %{
             custody_default_bytes: 25_000_000,
             custody_max_bytes: 25_000_000,
             custody_chunk_bytes: 25_000_000,
             custody_concurrent_transfers: 2,
             custody_stage_seconds: 7200,
             ingest_max_bytes: 25_000_000
           } = Tejente.Knowledge.Shared.Application.Deps.default_config()

    assert Settings.custody(%{"TEJENTE_CUSTODY_MAX_MB" => " "}) == Settings.custody(%{})
  end

  test "CU10 CU13 CU6 each variable changes its value, in MB of 1,000,000 bytes and seconds" do
    assert {:ok,
            %{
              default_bytes: 5_000_000,
              max_bytes: 100_000_000,
              upload_link_seconds: 60,
              download_link_seconds: 7200,
              chunk_bytes: 10_000_000,
              concurrent_transfers: 4,
              chunked_link_seconds: 300
            }} =
             Settings.custody(%{
               "TEJENTE_CUSTODY_DEFAULT_MB" => "5",
               "TEJENTE_CUSTODY_MAX_MB" => "100",
               "TEJENTE_UPLOAD_LINK_SECONDS" => "60",
               "TEJENTE_DOWNLOAD_LINK_SECONDS" => "7200",
               "TEJENTE_CUSTODY_CHUNK_MB" => "10",
               "TEJENTE_CUSTODY_CONCURRENT_TRANSFERS" => "4",
               "TEJENTE_CHUNKED_LINK_SECONDS" => "300"
             })
  end

  test "CU18 the maximum goes up to 1024 MB and the part size is at most 100 MB" do
    assert {:ok, %{max_bytes: 1_024_000_000, default_bytes: 25_000_000}} =
             Settings.custody(%{"TEJENTE_CUSTODY_MAX_MB" => "1024"})

    assert {:error, message} = Settings.custody(%{"TEJENTE_CUSTODY_MAX_MB" => "1025"})
    assert message =~ "TEJENTE_CUSTODY_MAX_MB" and message =~ "1024"

    assert {:ok, %{chunk_bytes: 100_000_000}} =
             Settings.custody(%{"TEJENTE_CUSTODY_CHUNK_MB" => "100"})

    assert {:error, message} = Settings.custody(%{"TEJENTE_CUSTODY_CHUNK_MB" => "101"})
    assert message =~ "TEJENTE_CUSTODY_CHUNK_MB" and message =~ "100"
  end

  test "CU10 CU13 CU6 a value that is not a positive whole number is refused, naming the variable" do
    for name <- Settings.custody_variables(), bad <- ["0", "-1", "abc", "2.5", "10MB"] do
      assert {:error, message} = Settings.custody(%{name => bad})
      assert message =~ name, "#{name}=#{bad}: #{message}"
    end
  end

  test "CU10 a maximum above 1024 MB or a default above the maximum is refused, naming it" do
    assert {:error, message} = Settings.custody(%{"TEJENTE_CUSTODY_MAX_MB" => "1025"})
    assert message =~ "TEJENTE_CUSTODY_MAX_MB" and message =~ "1024"

    assert {:error, message} = Settings.custody(%{"TEJENTE_CUSTODY_DEFAULT_MB" => "26"})
    assert message =~ "TEJENTE_CUSTODY_DEFAULT_MB"

    # the default not set is 25: lowering only the maximum says which two variables disagree
    assert {:error, message} = Settings.custody(%{"TEJENTE_CUSTODY_MAX_MB" => "10"})
    assert message =~ "TEJENTE_CUSTODY_DEFAULT_MB" and message =~ "TEJENTE_CUSTODY_MAX_MB"
  end

  test "IN19 the page limit is 100 unless set, and a bad value stops the server saying why" do
    alias Tejente.Knowledge.Shared.Infrastructure.Settings

    assert Settings.ingest_max_pages(%{}) == {:ok, 100}
    assert Settings.ingest_max_pages(%{"TEJENTE_INGEST_MAX_PAGES" => "50"}) == {:ok, 50}

    for bad <- ["0", "-1", "abc", "10x"] do
      assert Settings.ingest_max_pages(%{"TEJENTE_INGEST_MAX_PAGES" => bad}) ==
               {:error, "TEJENTE_INGEST_MAX_PAGES must be a positive whole number"}
    end
  end

  @s3 %{
    "TEJENTE_VAULT_BACKEND" => "s3",
    "TEJENTE_S3_ENDPOINT" => "http://localhost:8333",
    "TEJENTE_S3_BUCKET" => "tejente-vault",
    "TEJENTE_S3_REGION" => "us-east-1",
    "TEJENTE_S3_ACCESS_KEY" => "access-key-value",
    "TEJENTE_S3_SECRET_KEY" => "secret-key-value"
  }

  test "AD7 the vault is on disk unless said otherwise, and the S3 variables are then ignored" do
    assert read!().s3 == nil
    assert read!(%{"TEJENTE_VAULT_BACKEND" => ""}).s3 == nil

    assert read!(%{"TEJENTE_VAULT_BACKEND" => "disk", "TEJENTE_S3_ENDPOINT" => "nonsense"}).s3 ==
             nil
  end

  test "AD7 reads the S3 vault, with path-style addressing and no prefix unless said" do
    assert %{
             endpoint: "http://localhost:8333",
             bucket: "tejente-vault",
             region: "us-east-1",
             access_key: "access-key-value",
             secret_key: "secret-key-value",
             prefix: "",
             path_style: true
           } = read!(@s3).s3

    assert %{prefix: "files/prod", path_style: false, endpoint: "https://s3.example.com"} =
             read!(
               Map.merge(@s3, %{
                 "TEJENTE_S3_ENDPOINT" => "https://s3.example.com/",
                 "TEJENTE_S3_PREFIX" => "/files/prod/",
                 "TEJENTE_S3_PATH_STYLE" => "false"
               })
             ).s3
  end

  test "AD9 on S3 the directory of the disk vault is not needed, and the key still is; on disk it is" do
    for env <- [Map.put(@s3, "TEJENTE_VAULT_DIR", ""), Map.put(@s3, "TEJENTE_VAULT_DIR", " ")] do
      assert %{dir: nil, key: key} = read!(env).vault
      assert byte_size(key) == 32
    end

    assert read!(@s3).vault.dir == "/tmp/vault"
    assert error(Map.put(@s3, "TEJENTE_VAULT_KEY", "")) =~ "TEJENTE_VAULT_KEY"

    disk = Map.merge(@s3, %{"TEJENTE_VAULT_BACKEND" => "", "TEJENTE_VAULT_DIR" => ""})
    assert error(disk) =~ "TEJENTE_VAULT_DIR"
  end

  test "AD7 an incomplete or unknown S3 value stops the start naming the variable" do
    for name <- ~w(TEJENTE_S3_ENDPOINT TEJENTE_S3_BUCKET TEJENTE_S3_REGION TEJENTE_S3_ACCESS_KEY
                   TEJENTE_S3_SECRET_KEY) do
      assert error(Map.put(@s3, name, "")) =~ name
    end

    for {name, value} <- [
          {"TEJENTE_VAULT_BACKEND", "minio"},
          {"TEJENTE_S3_ENDPOINT", "localhost:8333"},
          {"TEJENTE_S3_ENDPOINT", "http://user:hidden-password@localhost:8333"},
          {"TEJENTE_S3_ENDPOINT", "http://localhost:8333/some/path"},
          {"TEJENTE_S3_BUCKET", "Not A Bucket"},
          {"TEJENTE_S3_PREFIX", "a/../b"},
          {"TEJENTE_S3_PATH_STYLE", "maybe"}
        ] do
      message = error(Map.put(@s3, name, value))
      assert message =~ name
      refute message =~ "hidden-password"
      refute message =~ "secret-key-value"
    end
  end

  test "AD7 the credentials do not show when the settings are inspected" do
    shown = inspect(read!(@s3), limit: :infinity, printable_limit: :infinity)
    refute shown =~ "secret-key-value"
    refute shown =~ "access-key-value"
    assert shown =~ "tejente-vault"
  end
end
