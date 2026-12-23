defmodule TejenteWeb.Onboarding.RuntimeConfigTest do
  # ON5, ON6: what a release wires for the system check. Without the AI probe the page would call the AI
  # correct without ever asking it.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Infrastructure.OpenRouterProbe
  alias TejenteWeb.Composition

  @runtime Path.expand("../../../../../config/runtime.exs", __DIR__)

  # what a release needs to get to the end of runtime.exs; nothing is connected to
  @prod %{
    "DATABASE_URL" => "ecto://postgres:postgres@localhost:5436/none",
    "OPENROUTER_API_KEY" => "test",
    "TEJENTE_VAULT_DIR" => "/tmp/none",
    "TEJENTE_VAULT_KEY" => Base.encode64(:binary.copy(<<1>>, 32)),
    "SECRET_KEY_BASE" => String.duplicate("a", 64)
  }

  defp release(vars) do
    vars = Map.merge(@prod, vars)
    names = ["RESEND_API_KEY", "TEJENTE_MAIL_FROM", "TEJENTE_PUBLIC_URL" | Map.keys(@prod)]
    before = Map.new(names, &{&1, System.get_env(&1)})

    try do
      Enum.each(names, &System.delete_env/1)
      System.put_env(vars)
      Config.Reader.read!(@runtime, env: :prod)
    after
      for {name, value} <- before,
          do: if(value, do: System.put_env(name, value), else: System.delete_env(name))
    end
  end

  test "ON5 a release probes the AI with real calls" do
    config = release(%{})[:tejente_web][Composition]
    assert config[:ai_probe] == OpenRouterProbe
  end

  test "ON6 a release without mail still knows the sender it has" do
    mail = release(%{"TEJENTE_MAIL_FROM" => "a@example.com"})[:tejente_web][TejenteWeb.Mail]
    assert mail[:adapter] == TejenteWeb.Mail.None
    assert mail[:from] == "a@example.com"
  end
end
