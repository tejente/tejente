defmodule Tejente.Knowledge.DocumentAddressTest do
  # CU27 (ADR-094): which addresses a custody link may hold. Pure.
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Documents.Domain.Address

  test "CU27 https, http and application links are admitted as they were written" do
    for address <- [
          "https://example.com/a?b=c#d",
          "http://example.com",
          "HTTPS://Example.com/Path",
          "obsidian://open?vault=notes&file=plan",
          "slack://channel?team=T1&id=C1",
          "mailto:ana@example.com",
          "https://example.com:8443/x"
        ] do
      assert {:ok, ^address} = Address.check(address)
    end
  end

  test "CU27 a scheme that runs or embeds content is refused, in any case" do
    for address <- [
          "javascript:alert(1)",
          "JavaScript:alert(1)",
          "data:text/html,<b>x</b>",
          "file:///etc/passwd",
          "vbscript:msgbox(1)",
          "blob:https://example.com/uuid"
        ] do
      assert {:error, :scheme_not_allowed} = Address.check(address), address
    end
  end

  test "CU27 an address with a user and password, or without a scheme or host, is refused" do
    assert {:error, :credentials} = Address.check("https://user:secret@example.com/")
    assert {:error, :credentials} = Address.check("https://user@example.com/")
    assert {:error, :credentials} = Address.check("app://user:pw@host")
    assert {:error, :no_scheme} = Address.check("example.com/page")
    assert {:error, :no_scheme} = Address.check("//example.com/page")
    assert {:error, :no_host} = Address.check("https://")
    assert {:error, :no_host} = Address.check("http:///path")
  end

  test "CU27 control characters, spaces, an empty value and more than 2000 characters are refused" do
    assert {:error, :empty} = Address.check("")
    assert {:error, :empty} = Address.check(nil)
    assert {:error, :control} = Address.check("https://example.com/\nx")
    assert {:error, :control} = Address.check("java\tscript:alert(1)")
    assert {:error, :control} = Address.check("https://example.com/\u0000")
    assert {:error, :control} = Address.check(" https://example.com")
    assert {:error, :control} = Address.check("https://exa mple.com")

    ok = "https://example.com/" <> String.duplicate("a", 2000 - 20)
    assert String.length(ok) == 2000
    assert {:ok, ^ok} = Address.check(ok)
    assert {:error, :too_long} = Address.check(ok <> "a")
  end

  test "CU27 every refusal has a message that names the rule" do
    for reason <- [
          :empty,
          :control,
          :too_long,
          :no_scheme,
          :scheme_not_allowed,
          :credentials,
          :no_host
        ] do
      assert Address.message(reason) =~ "address"
    end
  end
end
