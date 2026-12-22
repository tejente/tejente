defmodule Tejente.Knowledge.DiskVaultSuiteTest do
  # The shared vault suite against the disk. Like AdaptersTest it owns the DiskVault configuration.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.DiskVault

  use Tejente.Knowledge.Test.VaultSuite, vault: Tejente.Knowledge.Shared.Infrastructure.DiskVault

  defp vault_setup do
    dir = Path.join(System.tmp_dir!(), "vault-suite-#{System.unique_integer([:positive])}")
    previous = Application.get_env(:tejente_knowledge, DiskVault)
    Application.put_env(:tejente_knowledge, DiskVault, dir: dir, key: :binary.copy(<<5>>, 32))

    on_exit(fn ->
      File.rm_rf!(dir)

      if previous,
        do: Application.put_env(:tejente_knowledge, DiskVault, previous),
        else: Application.delete_env(:tejente_knowledge, DiskVault)
    end)

    %{scope: Scope.new("acme"), other: Scope.new("globex")}
  end
end

defmodule Tejente.Knowledge.S3VaultSuiteTest do
  # The shared vault suite against S3 (SeaweedFS), with the records in Postgres.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Test.S3Server

  # before the tests the suite defines, or they are not tagged
  @moduletag :s3

  use Tejente.Knowledge.Test.VaultSuite, vault: Tejente.Knowledge.Shared.Infrastructure.S3Vault

  setup_all do
    S3Server.ready!(S3Server.config())
    :ok
  end

  defp vault_setup do
    S3Server.configure!(S3Server.config())
    %{scope: Scope.new("acme"), other: Scope.new("globex")}
  end
end

defmodule Tejente.Knowledge.S3StubVaultSuiteTest do
  # The same suite over the stub, so it also runs where there is no S3 server. It proves the logic of the
  # adapter and nothing of the compatibility with a real server, which is the module above.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Test.{S3Server, S3Stub}

  use Tejente.Knowledge.Test.VaultSuite, vault: Tejente.Knowledge.Shared.Infrastructure.S3Vault

  defp vault_setup do
    {:ok, _} = Application.ensure_all_started(:inets)
    S3Server.configure!(S3Stub.start().config)
    %{scope: Scope.new("acme"), other: Scope.new("globex")}
  end
end
