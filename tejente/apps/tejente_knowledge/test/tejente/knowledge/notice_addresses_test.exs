defmodule Tejente.Knowledge.NoticeAddressesTest do
  # XN7 (SPRINT-149, ADR-142): no e-mail address leaves in a notice, however it is written.
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.ExternalSystems.Domain.NoticeBody

  defp said(text) do
    notice = %{said: text, case: %{history: [], phases: [], works: []}}
    notice |> NoticeBody.encode() |> JSON.decode!() |> Map.fetch!("said")
  end

  @addresses [
    "ana@acme.com",
    "ana.ruiz+x@mail.acme.co.uk",
    "ana%40acme.com",
    "ana%2540acme.com",
    "ana%252540acme.com",
    "ana%40acme%2Ecom",
    "ana%EF%BC%A0acme.com",
    "ana%ef%b9%abacme.com",
    "ana&#64;acme.com",
    "ana&#x40;acme.com",
    "ana&commat;acme.com",
    "ana\\u0040acme.com",
    "ana＠acme.com",
    "ana﹫acme.com",
    "ａｎａ＠ａｃｍｅ．ｃｏｍ",
    "\"ana b\"@acme.com",
    "\"ana@b\"@acme.com",
    "josé.núñez@compañía.es",
    "用户@例子。公司",
    "ana/ventas@acme.com",
    "o'brien@acme.com",
    "ana@localhost",
    "ana@LOCALHOST",
    "ana@[10.0.0.1]",
    "ana@[IPv6:2001:db8::1]",
    "ana@10.0.0.1"
  ]

  test "XN7 takes out an e-mail address however it is written" do
    for address <- @addresses do
      assert {address, said("write to #{address} today")} ==
               {address, "write to [e-mail removed] today"}
    end
  end

  test "XN7 takes out an address inside a link or a name, with what is stuck to it" do
    for text <- [
          "https://x.test/?m=ana%40acme.com&n=1",
          "mailto:ana@acme.com",
          "Ana <ana@acme.com>",
          "(ana@acme.com), and",
          "junk@ana@acme.com",
          "ana@acme.com@x"
        ] do
      out = said(text)
      assert {text, out =~ "acme"} == {text, false}
      assert out =~ "[e-mail removed]"
    end
  end

  test "XN7 keeps what has an at sign and is no address" do
    for text <- [
          "react@18",
          "react@18.2.0 and pkg@1.0.0-rc",
          "actions/checkout@v4",
          "npm install pkg@latest",
          "ask @marta, 50% & more",
          "100%40 of them"
        ] do
      assert said(text) == text
    end
  end

  test "XN7 takes them out of 200,000 characters without spaces in well under a second" do
    size = 200_000

    for {name, text} <- [
          local: String.duplicate("a", size) <> "@acme.com",
          domain: "ana@" <> String.duplicate("a.", div(size, 2)) <> "com",
          ats: String.duplicate("a@", div(size, 2)),
          dots: "a@" <> String.duplicate(".", size),
          percents: String.duplicate("%25", div(size, 3)),
          quotes: String.duplicate("\"a", div(size, 2)),
          amps: String.duplicate("&#", div(size, 2)),
          plain: String.duplicate("a", size)
        ] do
      {time, out} = :timer.tc(fn -> said(text) end)
      assert {name, time < 800_000} == {name, true}

      if name in [:local, :domain], do: assert({name, out} == {name, "[e-mail removed]"})
    end
  end
end
