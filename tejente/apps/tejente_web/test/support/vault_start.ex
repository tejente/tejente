defmodule TejenteWeb.Test.VaultStart do
  @moduledoc """
  `config/runtime.exs` read as a release start reads it, with the vault variables given: what a test
  of the vault backend configures the applications with. Nothing is connected to.
  """
  @root Path.expand("../../../..", __DIR__)
  @runtime Path.join(@root, "config/runtime.exs")

  @vault ~w(TEJENTE_VAULT_BACKEND TEJENTE_S3_ENDPOINT TEJENTE_S3_BUCKET TEJENTE_S3_REGION
            TEJENTE_S3_ACCESS_KEY TEJENTE_S3_SECRET_KEY TEJENTE_S3_PREFIX TEJENTE_S3_PATH_STYLE
            TEJENTE_JOBS_INTERVAL)

  @doc "The configuration of a release started with `vars`; raises what the start would raise."
  def read(vars) do
    base = %{
      "DATABASE_URL" => "ecto://postgres:postgres@localhost:5436/none",
      "OPENROUTER_API_KEY" => "test",
      "TEJENTE_VAULT_DIR" => "/tmp/none",
      "TEJENTE_VAULT_KEY" => Base.encode64(:binary.copy(<<1>>, 32)),
      "SECRET_KEY_BASE" => String.duplicate("a", 64)
    }

    names = @vault ++ Map.keys(base)
    before = Map.new(names, &{&1, System.get_env(&1)})

    try do
      Enum.each(names, &System.delete_env/1)
      System.put_env(Map.merge(base, vars))
      Config.Reader.read!(@runtime, env: :prod)
    after
      for {name, value} <- before,
          do: if(value, do: System.put_env(name, value), else: System.delete_env(name))
    end
  end
end
