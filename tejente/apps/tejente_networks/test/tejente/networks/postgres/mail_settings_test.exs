defmodule Tejente.Networks.Postgres.MailSettingsTest do
  # ML5: the row of the mail of a network and the cipher of its secret, as in production.
  use Tejente.Networks.Test.DataCase, async: false

  alias Tejente.Networks.Settings.Domain.MailSettings
  alias Tejente.Networks.Settings.Infrastructure.NetworkMailCipher
  alias Tejente.Networks.Settings.Infrastructure.Persistence.EctoMailSettingsRepository, as: Mail

  @moduletag :postgres
  @revision ~U[2026-12-23 10:00:00.000001Z]

  defp settings(attrs \\ %{}) do
    struct!(
      %MailSettings{
        network_id: "estudio",
        provider: "smtp",
        from: "red@estudio.es",
        host: "smtp.estudio.es",
        port: 587,
        encryption: "starttls",
        username: "red",
        secret: NetworkMailCipher.encrypt("estudio", "s3cret-passw0rd"),
        updated_at: @revision
      },
      attrs
    )
  end

  test "ML5 one row per network, replaced on save, deleted by network" do
    assert Mail.get("estudio") == nil
    assert :ok = Mail.save(settings())
    assert :ok = Mail.save(settings(%{host: "mail.estudio.es"}))
    assert %{host: "mail.estudio.es", from: "red@estudio.es"} = Mail.get("estudio")
    assert :ok = Mail.delete("estudio")
    assert Mail.get("estudio") == nil
  end

  test "ML7 the failure is kept for the revision that failed and a save forgets it" do
    :ok = Mail.save(settings())
    :ok = Mail.mark_failed("estudio", DateTime.add(@revision, -1), @revision, "timeout")
    assert %{failure: nil} = Mail.get("estudio")
    :ok = Mail.mark_failed("estudio", @revision, @revision, "timeout")
    assert %{failure: "timeout", failed_at: @revision} = Mail.get("estudio")
    :ok = Mail.clear_failure("estudio", @revision)
    assert %{failure: nil, failed_at: nil} = Mail.get("estudio")
    :ok = Mail.mark_failed("estudio", @revision, @revision, "timeout")
    :ok = Mail.save(settings())
    assert %{failure: nil} = Mail.get("estudio")
  end

  test "ML5 the column holds no plain secret and it opens only for its own network and key" do
    :ok = Mail.save(settings())

    %{rows: [[stored]]} =
      Repo.query!("SELECT secret FROM networks.mail_settings WHERE network_id = 'estudio'")

    refute stored =~ "s3cret-passw0rd"
    assert {:ok, "s3cret-passw0rd"} = NetworkMailCipher.decrypt("estudio", stored)
    assert :error = NetworkMailCipher.decrypt("taller", stored)

    previous = Application.fetch_env!(:tejente_networks, NetworkMailCipher)

    Application.put_env(:tejente_networks, NetworkMailCipher,
      key: Base.encode64(:binary.copy("k", 32))
    )

    on_exit(fn -> Application.put_env(:tejente_networks, NetworkMailCipher, previous) end)
    assert :error = NetworkMailCipher.decrypt("estudio", stored)
  end
end
