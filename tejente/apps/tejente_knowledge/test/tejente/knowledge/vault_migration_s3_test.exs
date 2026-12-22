defmodule Tejente.Knowledge.VaultMigrationS3Test do
  # AD10-AD13 against the S3 server of the tests (SeaweedFS).
  use ExUnit.Case, async: false

  use Tejente.Knowledge.Test.VaultMigrationCase

  alias Tejente.Knowledge.Test.S3Server

  @moduletag :s3

  setup_all do
    S3Server.ready!(S3Server.config())
    :ok
  end

  defp s3_config, do: S3Server.config()
end
