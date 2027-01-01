defmodule TejenteWeb.AwaitingMemberTest do
  # NI12 (SPRINT-181): why an invitation to the e-mail of who waits is refused, by screen and by MCP.
  use ExUnit.Case, async: true

  alias TejenteWeb.Mcp.AdminErrors
  alias TejenteWeb.MemberErrors

  test "NI12 the refusal says under which actor id the person already waits" do
    error = {:awaiting_member, "pepe"}

    assert Gettext.with_locale(TejenteWeb.Gettext, "en", fn ->
             MemberErrors.describe(error, %{})
           end) =~
             "“pepe”"

    assert Gettext.with_locale(TejenteWeb.Gettext, "es", fn ->
             MemberErrors.describe(error, %{})
           end) =~
             "todavía no ha entrado"

    assert {"awaiting_member", text} = AdminErrors.render(error)
    assert text =~ "“pepe”"
  end
end
