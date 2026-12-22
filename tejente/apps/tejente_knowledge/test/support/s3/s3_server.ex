defmodule Tejente.Knowledge.Test.S3Server do
  @moduledoc """
  The S3 server the tests run against: SeaweedFS, as `docker-compose.yml` and CI start it, at
  `TEJENTE_TEST_S3_ENDPOINT` (`http://localhost:8333`). Without one the tests tagged `:s3` fail; they are
  only left out when `TEJENTE_TEST_S3=off` says so, and the run prints it.
  """
  alias Ecto.Adapters.SQL.Sandbox
  alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, Repo, S3, S3Vault}
  alias Tejente.Knowledge.Test.Postgres

  @bucket "tejente-test"

  @doc "What `test_helper.exs` excludes."
  def excluded do
    if System.get_env("TEJENTE_TEST_S3") == "off" do
      IO.puts(
        :stderr,
        "\n!! S3 WAS NOT TESTED: TEJENTE_TEST_S3=off leaves out every test tagged :s3 !!\n"
      )

      [:s3]
    else
      []
    end
  end

  @doc "The settings of the server, as variables of the environment."
  def environment(prefix) do
    %{
      "TEJENTE_VAULT_BACKEND" => "s3",
      "TEJENTE_S3_ENDPOINT" =>
        System.get_env("TEJENTE_TEST_S3_ENDPOINT") || "http://localhost:8333",
      "TEJENTE_S3_BUCKET" => @bucket,
      "TEJENTE_S3_REGION" => "us-east-1",
      # the identity of scripts/seaweedfs/s3.json: a test value, for a server of tests
      "TEJENTE_S3_ACCESS_KEY" => "tejente-test",
      "TEJENTE_S3_SECRET_KEY" => "tejente-test-secret",
      "TEJENTE_S3_PREFIX" => prefix
    }
  end

  @doc "A configuration with a prefix of its own, so a test sees only its objects."
  def config(changes \\ []) do
    env = environment("t-" <> Base.encode16(:crypto.strong_rand_bytes(6), case: :lower))

    struct!(
      %S3.Config{
        endpoint: env["TEJENTE_S3_ENDPOINT"],
        bucket: env["TEJENTE_S3_BUCKET"],
        region: env["TEJENTE_S3_REGION"],
        access_key: env["TEJENTE_S3_ACCESS_KEY"],
        secret_key: env["TEJENTE_S3_SECRET_KEY"],
        prefix: env["TEJENTE_S3_PREFIX"],
        part_bytes: 5 * 1024 * 1024,
        retry_delay: 10
      },
      changes
    )
  end

  @doc "Waits for the server (30 s at most) and makes the bucket. Raises when it cannot be used."
  def ready!(config, attempts \\ 60) do
    {:ok, _} = Application.ensure_all_started(:inets)

    result =
      with :ok <- S3.create_bucket(config),
           # a server that has just started lists before it can write
           :ok <- S3.put(config, config.prefix <> "/ready", "ready"),
           do: S3.delete(config, config.prefix <> "/ready")

    case result do
      :ok ->
        config

      {:error, _} when attempts > 1 ->
        Process.sleep(500)
        ready!(config, attempts - 1)

      {:error, reason} ->
        raise "the S3 server of the tests at #{config.endpoint} cannot be used " <>
                "(#{inspect(reason)}): start SeaweedFS (docker compose up -d s3) or say " <>
                "TEJENTE_TEST_S3=off to leave S3 untested"
    end
  end

  @doc """
  Configures the S3 vault with `config` (and a directory for the parts) until the test ends, over real
  connections and empty tables: the module must be `async: false`.
  """
  def configure!(config) do
    :ok = Postgres.real_connections_for_a_test()
    Postgres.empty!()

    dir = Path.join(System.tmp_dir!(), "s3-vault-#{System.unique_integer([:positive])}")
    before = for module <- [DiskVault, S3Vault], do: {module, env(module)}

    Application.put_env(:tejente_knowledge, DiskVault, dir: dir, key: :binary.copy(<<9>>, 32))
    Application.put_env(:tejente_knowledge, S3Vault, s3: config)

    ExUnit.Callbacks.on_exit(fn ->
      File.rm_rf!(dir)
      Enum.each(before, &restore/1)
      Sandbox.mode(Repo, :manual)
    end)

    dir
  end

  defp restore({module, nil}), do: Application.delete_env(:tejente_knowledge, module)
  defp restore({module, value}), do: Application.put_env(:tejente_knowledge, module, value)

  defp env(module), do: Application.get_env(:tejente_knowledge, module)
end
