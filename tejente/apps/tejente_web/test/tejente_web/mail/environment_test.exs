defmodule TejenteWeb.Mail.EnvironmentTest do
  # ML1, ML3 (SPRINT-107): what a release reads of the mail from its variables, and when it refuses to start.
  use ExUnit.Case, async: false

  @runtime Path.expand("../../../../../config/runtime.exs", __DIR__)

  @prod %{
    "DATABASE_URL" => "ecto://postgres:postgres@localhost:5436/none",
    "OPENROUTER_API_KEY" => "test",
    "TEJENTE_VAULT_DIR" => "/tmp/none",
    "TEJENTE_VAULT_KEY" => Base.encode64(:binary.copy(<<1>>, 32)),
    "SECRET_KEY_BASE" => String.duplicate("a", 64)
  }
  @mail_names ~w(RESEND_API_KEY TEJENTE_MAIL_FROM TEJENTE_PUBLIC_URL TEJENTE_SMTP_HOST TEJENTE_SMTP_PORT
                 TEJENTE_SMTP_USERNAME TEJENTE_SMTP_PASSWORD TEJENTE_SMTP_TLS)

  @smtp %{
    "TEJENTE_SMTP_HOST" => "smtp.example.com",
    "TEJENTE_MAIL_FROM" => "Tejente <red@example.com>",
    "TEJENTE_PUBLIC_URL" => "https://red.example.com"
  }
  @login %{"TEJENTE_SMTP_USERNAME" => "red", "TEJENTE_SMTP_PASSWORD" => "pa55-never-shown"}

  defp release(vars) do
    vars = Map.merge(@prod, vars)
    names = Enum.uniq(@mail_names ++ Map.keys(@prod))
    before = Map.new(names, &{&1, System.get_env(&1)})

    try do
      Enum.each(names, &System.delete_env/1)
      System.put_env(vars)
      Config.Reader.read!(@runtime, env: :prod)[:tejente_web][TejenteWeb.Mail]
    after
      for {name, value} <- before,
          do: if(value, do: System.put_env(name, value), else: System.delete_env(name))
    end
  end

  test "ML3 SMTP with its defaults: port 587 with STARTTLS and no user" do
    mail = release(@smtp)
    assert mail[:adapter] == TejenteWeb.Mail.Smtp
    assert {mail[:host], mail[:port], mail[:tls]} == {"smtp.example.com", 587, :starttls}
    assert {mail[:username], mail[:password]} == {nil, nil}
    assert mail[:from] == "Tejente <red@example.com>"
    assert mail[:public_url] == "https://red.example.com"
    assert mail[:variables] == ["TEJENTE_SMTP_HOST"]
  end

  test "ML3 the port says how to encrypt, and TEJENTE_SMTP_TLS overrides it" do
    assert release(Map.put(@smtp, "TEJENTE_SMTP_PORT", "465"))[:tls] == :tls
    assert release(Map.put(@smtp, "TEJENTE_SMTP_PORT", "2525"))[:tls] == :starttls

    forced = Map.merge(@smtp, %{"TEJENTE_SMTP_PORT" => "2465", "TEJENTE_SMTP_TLS" => "tls"})
    assert release(forced)[:tls] == :tls

    login = release(Map.merge(@smtp, @login))
    assert {login[:username], login[:password]} == {"red", "pa55-never-shown"}

    assert login[:variables] ==
             ~w(TEJENTE_SMTP_HOST TEJENTE_SMTP_USERNAME TEJENTE_SMTP_PASSWORD)
  end

  test "ML1 the configuration with Resend of today still starts, and without mail too" do
    mail =
      release(%{
        "RESEND_API_KEY" => "re_key",
        "TEJENTE_MAIL_FROM" => "a@example.com",
        "TEJENTE_PUBLIC_URL" => "https://red.example.com"
      })

    assert mail[:adapter] == TejenteWeb.Mail.Resend
    assert mail[:api_key] == "re_key"
    assert release(%{"TEJENTE_MAIL_FROM" => "a@example.com"})[:adapter] == TejenteWeb.Mail.None
    assert release(%{})[:adapter] == TejenteWeb.Mail.None
  end

  @refused [
    {"TEJENTE_MAIL_FROM", %{drop: ["TEJENTE_MAIL_FROM"]}},
    {"TEJENTE_PUBLIC_URL", %{drop: ["TEJENTE_PUBLIC_URL"]}},
    {"TEJENTE_SMTP_HOST", %{drop: ["TEJENTE_SMTP_HOST"], set: %{"TEJENTE_SMTP_PORT" => "465"}}},
    {"TEJENTE_SMTP_HOST",
     %{drop: ["TEJENTE_SMTP_HOST"], set: %{"TEJENTE_SMTP_PASSWORD" => "pa55-never-shown"}}},
    {"TEJENTE_SMTP_HOST", %{set: %{"TEJENTE_SMTP_HOST" => "smtp://smtp.example.com"}}},
    {"TEJENTE_SMTP_HOST", %{set: %{"TEJENTE_SMTP_HOST" => "smtp.example.com:587"}}},
    {"TEJENTE_SMTP_PORT", %{set: %{"TEJENTE_SMTP_PORT" => "0"}}},
    {"TEJENTE_SMTP_PORT", %{set: %{"TEJENTE_SMTP_PORT" => "70000"}}},
    {"TEJENTE_SMTP_PORT", %{set: %{"TEJENTE_SMTP_PORT" => "smtps"}}},
    {"TEJENTE_SMTP_TLS", %{set: %{"TEJENTE_SMTP_TLS" => "none"}}},
    {"TEJENTE_SMTP_PASSWORD", %{set: %{"TEJENTE_SMTP_USERNAME" => "red"}}},
    {"TEJENTE_SMTP_USERNAME", %{set: %{"TEJENTE_SMTP_PASSWORD" => "pa55-never-shown"}}},
    {"TEJENTE_MAIL_FROM", %{set: %{"TEJENTE_MAIL_FROM" => "Tejente"}}},
    {"TEJENTE_PUBLIC_URL", %{set: %{"TEJENTE_PUBLIC_URL" => "red.example.com"}}},
    {"RESEND_API_KEY", %{set: %{"RESEND_API_KEY" => "re_key"}}}
  ]

  for {{name, change}, index} <- Enum.with_index(@refused) do
    test "ML3 a release does not start and names #{name} (case #{index})" do
      change = unquote(Macro.escape(change))

      vars =
        @smtp
        |> Map.drop(Map.get(change, :drop, []))
        |> Map.merge(Map.get(change, :set, %{}))

      error = assert_raise RuntimeError, fn -> release(vars) end
      assert error.message =~ unquote(name)
      refute error.message =~ "pa55-never-shown"
      refute error.message =~ "re_key"
    end
  end
end
