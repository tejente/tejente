defmodule Tejente.Knowledge.VaultFailuresS3Test do
  # CU33 to CU35 with the vault on S3, against the S3 server of the tests, over the Ecto stores.
  use ExUnit.Case, async: false

  # before the tests are defined, or they would not carry it
  @moduletag :s3

  use Tejente.Knowledge.Test.VaultFailureCases

  alias Tejente.Knowledge.Shared.Infrastructure.{S3, S3Vault}
  alias Tejente.Knowledge.Shared.Infrastructure.S3Vault.Records
  alias Tejente.Knowledge.Test.{Postgres, S3Server}

  setup_all do
    S3Server.ready!(S3Server.config())
    :ok
  end

  setup do
    config = S3Server.config()
    S3Server.configure!(config)
    Process.put(:s3, config)
    %{config: config}
  end

  defp world(opts) do
    w = Postgres.world(opts)
    %{w | d: %{w.d | vault: S3Vault}}
  end

  defp configure(config), do: Application.put_env(:tejente_knowledge, S3Vault, s3: config)

  # the store runs against a server that does not answer
  defp down(store) do
    out_of_reach()
    store.()
  after
    configure(Process.get(:s3))
  end

  defp out_of_reach, do: configure(%{Process.get(:s3) | endpoint: "http://127.0.0.1:1"})

  test "CU34 whether a content is kept is answered with S3 out of reach" do
    %{d: d} = start()
    {:ok, _} = deposit(d)
    [%{versions: [%{vault_ref: ref}]}] = d.documents.list(d.scope, %{})

    out_of_reach()
    assert S3Vault.exists?(d.scope, ref)
    :ok = S3Vault.shred(d.scope, ref)
    refute S3Vault.exists?(d.scope, ref)
  end

  describe "S3 itself (CU35)" do
    test "CU35 with S3 down a small text, a link and a file of blocks count no download", %{
      config: config
    } do
      %{d: d} = start()
      {:ok, %{document_id: text}} = deposit(d)
      {:ok, %{document_id: link}} = deposit(d, %{text: nil, url: "https://example.org/roof"})
      stage!(d, "A file of blocks")

      {:ok, %{document_id: blocks}} =
        CompleteUpload.run(d, "pedro", complete_cmd("A file of blocks"))

      out_of_reach()
      for id <- [text, link, blocks], do: not_read(d, d, id)

      # streamed, its bytes are read after the download is recorded: it counts one (CU35)
      assert {:ok, got} = GetDocument.run(d, "pedro", %{document_id: blocks}, %{content: :stream})
      assert_raise Tejente.Knowledge.Shared.Domain.VaultReadError, fn -> Enum.join(got.stream) end
      assert [_] = downloads(d, blocks)

      configure(config)
      assert readable?(d, text) == true
      assert [_] = downloads(d, text)
    end

    test "CU35 an object that does not authenticate counts no download", %{config: config} do
      %{d: d} = start()
      {:ok, %{document_id: id}} = deposit(d)
      [%{versions: [%{vault_ref: ref}]}] = d.documents.list(d.scope, %{})
      :ok = S3.put(config, Records.find(d.scope, ref).object_key, :binary.copy(<<0>>, 90))

      not_read(d, d, id)
    end
  end
end
