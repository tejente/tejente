defmodule Tejente.Knowledge.Shared.Infrastructure.Settings do
  @moduledoc """
  Everything the process reads from the environment for the core (ID4): the
  OpenRouter key and models (an empty `TEJENTE_LLM_MODEL` turns the language model off), the
  thresholds (`TEJENTE_*_THRESHOLD`, measured with the default model, so another model without any
  tuning is `uncalibrated`), the vault, the notice webhook and where HTTP listens. A pure function
  of the environment map: `read/1` answers `{:ok, settings}` or `{:error, message}` naming the
  variable. The Ecto repo (`DATABASE_URL`) and the network settings (in the database) are not here.
  """

  alias Tejente.Knowledge.Shared.Infrastructure.S3

  @default_embedding_model "perplexity/pplx-embed-v1-0.6b"
  @default_llm_model "anthropic/claude-haiku-5.5"
  @default_judge_model "liquid/d1.3"

  # Measured with the default embedding model and Spanish text (ADR-028).
  @thresholds [
    answer: {"TEJENTE_ANSWER_THRESHOLD", 0.42},
    weak: {"TEJENTE_WEAK_THRESHOLD", 0.35},
    same_question: {"TEJENTE_SAME_QUESTION_SIMILARITY", 0.9},
    duplicate: {"TEJENTE_DUPLICATE_THRESHOLD", 0.87},
    update: {"TEJENTE_UPDATE_THRESHOLD", 0.75},
    gap_similarity: {"TEJENTE_GAP_SIMILARITY", 0.8},
    area_confidence: {"TEJENTE_AREA_CONFIDENCE", 0.42},
    subscription_similarity: {"TEJENTE_SUBSCRIPTION_SIMILARITY", 0.45}
  ]

  @mb 1_000_000
  # a file above the part size goes in parts (ADR-092); a part is one request, and Cloudflare takes 100 MB
  @custody_ceiling_mb 1024
  @chunk_ceiling_mb 100
  @custody [
    default_mb: {"TEJENTE_CUSTODY_DEFAULT_MB", 25},
    max_mb: {"TEJENTE_CUSTODY_MAX_MB", 25},
    upload_link_seconds: {"TEJENTE_UPLOAD_LINK_SECONDS", 1800},
    download_link_seconds: {"TEJENTE_DOWNLOAD_LINK_SECONDS", 900},
    chunk_mb: {"TEJENTE_CUSTODY_CHUNK_MB", 25},
    concurrent_transfers: {"TEJENTE_CUSTODY_CONCURRENT_TRANSFERS", 2},
    chunked_link_seconds: {"TEJENTE_CHUNKED_LINK_SECONDS", 7200}
  ]

  @doc "The variables `custody/1` reads."
  @spec custody_variables() :: [String.t()]
  def custody_variables, do: for({_key, {name, _default}} <- @custody, do: name)

  @doc """
  The custody limits, in bytes (MB of 1,000,000), and the link lifetimes, in seconds (ADR-091). Unset or
  empty is the default. Apart from `read/1` because they apply in development too.
  """
  @spec custody(%{optional(String.t()) => String.t()}) :: {:ok, map()} | {:error, String.t()}
  def custody(env) do
    with {:ok, values} <- positive_numbers(env),
         :ok <- within_ceiling(values.max_mb),
         :ok <- chunk_within_ceiling(values.chunk_mb),
         :ok <- default_within_max(values.default_mb, values.max_mb) do
      {:ok,
       %{
         default_bytes: values.default_mb * @mb,
         max_bytes: values.max_mb * @mb,
         upload_link_seconds: values.upload_link_seconds,
         download_link_seconds: values.download_link_seconds,
         chunk_bytes: values.chunk_mb * @mb,
         concurrent_transfers: values.concurrent_transfers,
         chunked_link_seconds: values.chunked_link_seconds
       }}
    end
  end

  defp positive_numbers(env) do
    Enum.reduce_while(@custody, {:ok, %{}}, fn {key, {name, default}}, {:ok, acc} ->
      case Integer.parse(blank(env[name]) || Integer.to_string(default)) do
        {n, ""} when n > 0 -> {:cont, {:ok, Map.put(acc, key, n)}}
        _ -> {:halt, {:error, "#{name} must be a positive whole number"}}
      end
    end)
  end

  defp within_ceiling(max_mb) when max_mb <= @custody_ceiling_mb, do: :ok

  defp within_ceiling(_max_mb),
    do: {:error, "TEJENTE_CUSTODY_MAX_MB must be at most #{@custody_ceiling_mb}"}

  defp chunk_within_ceiling(chunk_mb) when chunk_mb <= @chunk_ceiling_mb, do: :ok

  defp chunk_within_ceiling(_chunk_mb),
    do: {:error, "TEJENTE_CUSTODY_CHUNK_MB must be at most #{@chunk_ceiling_mb}"}

  defp default_within_max(default_mb, max_mb) when default_mb <= max_mb, do: :ok

  defp default_within_max(default_mb, max_mb),
    do:
      {:error,
       "TEJENTE_CUSTODY_DEFAULT_MB (#{default_mb}) must not be above TEJENTE_CUSTODY_MAX_MB (#{max_mb})"}

  @doc """
  The most pages of a file `ingest` reads (`TEJENTE_INGEST_MAX_PAGES`, ADR-099). Unset or empty is 100.
  Apart from `read/1` because it applies in development too.
  """
  @spec ingest_max_pages(%{optional(String.t()) => String.t()}) ::
          {:ok, pos_integer()} | {:error, String.t()}
  def ingest_max_pages(env) do
    case Integer.parse(blank(env["TEJENTE_INGEST_MAX_PAGES"]) || "100") do
      {n, ""} when n > 0 -> {:ok, n}
      _ -> {:error, "TEJENTE_INGEST_MAX_PAGES must be a positive whole number"}
    end
  end

  @doc """
  Whether `entity search` warns of the works in progress about the name (`TEJENTE_ENTITY_WORK_NOTICE`, EN38,
  ADR-163), and the warnings. On unless it is `false`; a value that is not valid turns it off, as whoever sets it
  most likely wants, and is warned about by the name of the variable. Apart from `tuning/1` because it applies in development too.
  """
  @spec entity_work_notice(%{optional(String.t()) => String.t()}) :: {boolean(), [String.t()]}
  def entity_work_notice(env) do
    case parse(:boolean, blank(env["TEJENTE_ENTITY_WORK_NOTICE"]) || "true") do
      {:ok, on?} ->
        {on?, []}

      :error ->
        {false, ["TEJENTE_ENTITY_WORK_NOTICE is not valid: it is off. It takes true or false"]}
    end
  end

  @tuning [
    claim_questions: {"TEJENTE_CLAIM_QUESTIONS", :count, "a whole number"},
    index_aliases: {"TEJENTE_INDEX_ALIASES", :boolean, "true or false"},
    alias_excerpt: {"TEJENTE_ALIAS_EXCERPT", :boolean, "true or false"},
    questions_inline:
      {"TEJENTE_QUESTIONS_INLINE", [:auto, :always, :never], "auto, always or never"},
    gap_crosscheck: {"TEJENTE_GAP_CROSSCHECK", :boolean, "true or false"},
    suggest_links:
      {"TEJENTE_SUGGEST_LINKS", [:off, :document, :network], "off, document or network"},
    link_threshold: {"TEJENTE_LINK_THRESHOLD", :share, "a number above 0 and up to 1"},
    max_links_per_claim: {"TEJENTE_MAX_LINKS_PER_CLAIM", :positive, "a positive whole number"}
  ]

  @doc """
  The tuning of search and import (ADR-039, IN13, IN17): what is set and valid, as overrides of the defaults of
  the core, and a warning for each value that is not valid. Those keep the default and do not stop the start,
  so an installation that works with one goes on working after an update (ID6). A warning names the variable, never its value.
  """
  @spec tuning(%{optional(String.t()) => String.t()}) :: {keyword(), [String.t()]}
  def tuning(env) do
    {values, warnings} =
      Enum.reduce(@tuning, {[], []}, fn {key, {name, kind, expected}}, {values, warnings} ->
        with value when is_binary(value) <- blank(env[name]),
             {:ok, parsed} <- parse(kind, value) do
          {[{key, parsed} | values], warnings}
        else
          nil ->
            {values, warnings}

          :error ->
            {values,
             ["#{name} is not valid: the default is used. It takes #{expected}" | warnings]}
        end
      end)

    {Enum.reverse(values), Enum.reverse(warnings)}
  end

  defp parse(:boolean, "true"), do: {:ok, true}
  defp parse(:boolean, "false"), do: {:ok, false}
  defp parse(:boolean, _), do: :error
  defp parse(:count, value), do: whole(value, 0)
  defp parse(:positive, value), do: whole(value, 1)

  defp parse(:share, value) do
    case Float.parse(value) do
      {x, ""} when x > 0 and x <= 1 -> {:ok, x}
      _ -> :error
    end
  end

  defp parse(options, value) when is_list(options) do
    case Enum.find(options, &(Atom.to_string(&1) == value)) do
      nil -> :error
      option -> {:ok, option}
    end
  end

  defp whole(value, minimum) do
    case Integer.parse(value) do
      {n, ""} when n >= minimum -> {:ok, n}
      _ -> :error
    end
  end

  def default_embedding_model, do: @default_embedding_model
  def default_llm_model, do: @default_llm_model
  def default_judge_model, do: @default_judge_model

  @spec read(%{optional(String.t()) => String.t()}) :: {:ok, map()} | {:error, String.t()}
  def read(env) do
    with {:ok, api_key} <- required(env, "OPENROUTER_API_KEY"),
         {:ok, s3} <- s3(env),
         {:ok, vault_dir} <- vault_dir(env, s3),
         {:ok, vault_key} <- vault_key(env),
         {:ok, webhook} <- webhook(env),
         {:ok, port} <- port(env),
         {:ok, interval} <- interval(env),
         {:ok, handoff_limit} <- handoff_limit(env),
         {:ok, dimensions} <- embedding_dimensions(env),
         {:ok, thresholds, tuned?} <- thresholds(env) do
      embedding = env["TEJENTE_EMBEDDING_MODEL"] |> blank() |> Kernel.||(@default_embedding_model)

      {:ok,
       %{
         thresholds: thresholds,
         embedding_dimensions: dimensions,
         uncalibrated: not tuned? and embedding != @default_embedding_model,
         open_router: %{
           api_key: api_key,
           embedding_model: embedding,
           llm_model: llm_model(env),
           judge_model: judge_model(env),
           zero_retention: env["TEJENTE_OPENROUTER_ZDR"] != "false"
         },
         vault: %{dir: vault_dir, key: vault_key},
         s3: s3,
         webhook_url: webhook,
         jobs_interval: interval,
         handoff_limit_per_hour: handoff_limit,
         http: %{host: blank(env["TEJENTE_HOST"]) || "127.0.0.1", port: port}
       }}
    end
  end

  defp blank(nil), do: nil
  defp blank(value), do: if(String.trim(value) == "", do: nil, else: String.trim(value))

  defp required(env, name) do
    case blank(env[name]) do
      nil -> {:error, "Set the environment variable #{name}"}
      value -> {:ok, value}
    end
  end

  # AD9: on S3 nothing is kept on disk, so the folder is only that of files a server had before
  defp vault_dir(env, nil), do: required(env, "TEJENTE_VAULT_DIR")
  defp vault_dir(env, _s3), do: {:ok, blank(env["TEJENTE_VAULT_DIR"])}

  defp vault_key(env) do
    with {:ok, encoded} <- required(env, "TEJENTE_VAULT_KEY"),
         {:ok, key} when byte_size(key) == 32 <- Base.decode64(encoded) do
      {:ok, key}
    else
      {:error, _} = missing ->
        missing

      _ ->
        {:error, "TEJENTE_VAULT_KEY must be 32 random bytes in base64 (openssl rand -base64 32)"}
    end
  end

  # AD7: where the files of the vault go. `disk` (unset) needs none of the S3 variables and reads none.
  # No message carries the value of a variable: one of them may be a credential.
  defp s3(env) do
    case blank(env["TEJENTE_VAULT_BACKEND"]) do
      backend when backend in [nil, "disk"] -> {:ok, nil}
      "s3" -> s3_config(env)
      _ -> {:error, "TEJENTE_VAULT_BACKEND must be disk or s3"}
    end
  end

  defp s3_config(env) do
    with {:ok, endpoint} <- s3_endpoint(env),
         {:ok, bucket} <- s3_bucket(env),
         {:ok, region} <- required(env, "TEJENTE_S3_REGION"),
         {:ok, access_key} <- required(env, "TEJENTE_S3_ACCESS_KEY"),
         {:ok, secret_key} <- required(env, "TEJENTE_S3_SECRET_KEY"),
         {:ok, prefix} <- s3_prefix(env),
         {:ok, path_style} <- s3_path_style(env) do
      {:ok,
       %S3.Config{
         endpoint: endpoint,
         bucket: bucket,
         region: region,
         access_key: access_key,
         secret_key: secret_key,
         prefix: prefix,
         path_style: path_style
       }}
    end
  end

  defp s3_endpoint(env) do
    with {:ok, value} <- required(env, "TEJENTE_S3_ENDPOINT") do
      case URI.new(value) do
        {:ok,
         %URI{scheme: scheme, host: host, userinfo: nil, query: nil, fragment: nil, path: path}}
        when scheme in ["http", "https"] and is_binary(host) and host != "" and
               path in [nil, "", "/"] ->
          {:ok, String.trim_trailing(value, "/")}

        _ ->
          {:error,
           "TEJENTE_S3_ENDPOINT must be an http(s) URL with no path, user or query, like " <>
             "https://s3.example.com"}
      end
    end
  end

  defp s3_bucket(env) do
    with {:ok, value} <- required(env, "TEJENTE_S3_BUCKET") do
      if value =~ ~r/^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$/,
        do: {:ok, value},
        else: {:error, "TEJENTE_S3_BUCKET must be a bucket name"}
    end
  end

  defp s3_prefix(env) do
    prefix = (blank(env["TEJENTE_S3_PREFIX"]) || "") |> String.trim("/")
    segments = String.split(prefix, "/")

    if prefix == "" or
         Enum.all?(segments, &(&1 =~ ~r/^[A-Za-z0-9._-]+$/ and &1 not in [".", ".."])),
       do: {:ok, prefix},
       else:
         {:error,
          "TEJENTE_S3_PREFIX may only have letters, numbers, dots, dashes and underscores, " <>
            "in folders separated by /"}
  end

  defp s3_path_style(env) do
    case blank(env["TEJENTE_S3_PATH_STYLE"]) do
      value when value in [nil, "true"] -> {:ok, true}
      "false" -> {:ok, false}
      _ -> {:error, "TEJENTE_S3_PATH_STYLE must be true or false"}
    end
  end

  defp webhook(env) do
    case blank(env["TEJENTE_WEBHOOK_URL"]) do
      nil ->
        {:ok, nil}

      url ->
        if url =~ ~r{^https?://},
          do: {:ok, url},
          else: {:error, "TEJENTE_WEBHOOK_URL must be an http(s) URL"}
    end
  end

  defp port(env) do
    case Integer.parse(blank(env["TEJENTE_PORT"]) || "3333") do
      {port, ""} when port in 0..65_535 -> {:ok, port}
      _ -> {:error, "TEJENTE_PORT must be a port number"}
    end
  end

  defp interval(env) do
    case Float.parse(blank(env["TEJENTE_JOBS_INTERVAL"]) || "60") do
      {seconds, ""} when seconds >= 0 -> {:ok, seconds}
      _ -> {:error, "TEJENTE_JOBS_INTERVAL must be a number of seconds"}
    end
  end

  # ID5: the size of the vectors, fixed in the database by the first migration
  defp embedding_dimensions(env) do
    case whole(blank(env["TEJENTE_EMBEDDING_DIMENSIONS"]) || "1024", 1) do
      {:ok, size} -> {:ok, size}
      :error -> {:error, "TEJENTE_EMBEDDING_DIMENSIONS must be a positive whole number"}
    end
  end

  # HO7: handoffs and replies an actor may write per hour. Unset or empty is the default (30); anything that is
  # not a positive whole number is refused at start: it never turns the limit off.
  defp handoff_limit(env) do
    case Integer.parse(blank(env["TEJENTE_HANDOFF_LIMIT_PER_HOUR"]) || "30") do
      {n, ""} when n > 0 -> {:ok, n}
      _ -> {:error, "TEJENTE_HANDOFF_LIMIT_PER_HOUR must be a positive whole number"}
    end
  end

  # Set but empty turns the language model off.
  defp llm_model(env) do
    case Map.fetch(env, "TEJENTE_LLM_MODEL") do
      :error -> @default_llm_model
      {:ok, value} -> blank(value)
    end
  end

  # The model of the answer judge (GP7); set but empty turns the judge off: no `answered` at all.
  defp judge_model(env) do
    case Map.fetch(env, "TEJENTE_JUDGE_MODEL") do
      :error -> @default_judge_model
      {:ok, value} -> blank(value)
    end
  end

  defp thresholds(env) do
    Enum.reduce_while(@thresholds, {:ok, %{}, false}, fn {key, {name, default}},
                                                         {:ok, acc, tuned?} ->
      case blank(env[name]) do
        nil -> {:cont, {:ok, Map.put(acc, key, default), tuned?}}
        value -> threshold(acc, key, name, value, tuned?)
      end
    end)
  end

  defp threshold(acc, key, name, value, _tuned?) do
    case Float.parse(value) do
      {n, ""} when n >= 0 and n <= 1 -> {:cont, {:ok, Map.put(acc, key, n), true}}
      _ -> {:halt, {:error, "#{name} must be a number between 0 and 1"}}
    end
  end
end
