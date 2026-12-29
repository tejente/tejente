defmodule Tejente.Knowledge.NoticeAddressesTest do
  # XN7 (SPRINT-149, ADR-142): no e-mail address leaves in a notice, however it is written.
  use ExUnit.Case, async: true
  use ExUnitProperties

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
    "\"ana\\\"b\"@acme.com",
    "josé.núñez@compañía.es",
    "用户@例子。公司",
    "ana/ventas@acme.com",
    "o'brien@acme.com",
    "ana@localhost",
    "ana@LOCALHOST",
    "ana@[10.0.0.1]",
    "ana@[IPv6:2001:db8::1]",
    "ana@10.0.0.1",
    # escaped as Markdown does
    "ana\\_garcia@acme.com",
    "ana\\.garcia\\-ruiz\\+x@acme.com",
    "ana\\@acme.com",
    "ana@acme\\.com",
    "ana\\_garcia@acme\\-corp\\.com"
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

  test "XN7 takes out an address that follows another at sign" do
    for text <- [
          "ana@acme.com/bob@acme.com",
          "ana@acme.com=bob@acme.com",
          "https://unpkg.com/react@18/?contact=ana@acme.com",
          "pkg@latest/ana@acme.com",
          "react@18.2.0|ana@acme.com",
          "git@host?to=ana@acme.com",
          "https://x.test/?u=%40ana&mail=ana@acme.com",
          "%40ana@acme.com",
          "ana@@acme.com",
          "@marta.ana@acme.com",
          "ana@acme.com.1"
        ] do
      out = said(text)
      assert {text, out =~ "ana@", out =~ "acme", out =~ "bob"} == {text, false, false, false}
    end
  end

  test "XN7 reads an address with invisible characters in it, and leaves other text as written" do
    for invisible <- ["\u200B", "\u00AD", "\u2060", "\uFEFF", "\u200D"],
        text <- [
          "ana#{invisible}@acme.com",
          "ana@ac#{invisible}me.com",
          "ana@acme#{invisible}.com"
        ] do
      assert {text, said("to #{text} now")} == {text, "to [e-mail removed] now"}
    end

    family = "\u{1F468}\u200D\u{1F469} at react@18\u00AD"
    assert said(family) == family
  end

  @kept ["react@18", "react@18.2.0", "pkg@latest", "@marta", "hello", "git@host"]
  # these end what an address takes before it
  @apart [" ", ":", ";", ",", "(", ")", "<", ">", "\n"]
  # these stick what stands on both sides together
  @stuck ["/", "=", "|", "?", "&", ".", "'", "", "%2F", "%3D", "%3F", "%26", "%2C", "%7C"]

  # none holds a letter of the local part or of the domain of another piece
  @addresses [
    "qxz@qxq.com",
    "qxz%40qxq.com",
    "qxz%2540qxq%2Ecom",
    "qxz＠qxq．com",
    "qxz&#64;qxq.com",
    "qxz@@qxq.com",
    "qxz\u200B@qx\u00ADq.com",
    "\"qxz j\"@qxq.com",
    "qxz@[10.0.0.1]"
  ]

  defp piece,
    do:
      one_of([
        tuple({constant(:kept), member_of(@kept)}),
        tuple({constant(:address), member_of(@addresses)})
      ])

  # [{joiner before, piece}], split at the joiners that end what an address takes
  defp groups(pieces) do
    Enum.chunk_while(
      pieces,
      [],
      fn {joiner, piece}, group ->
        if joiner in @apart and group != [],
          do: {:cont, Enum.reverse(group), [{joiner, piece}]},
          else: {:cont, [{joiner, piece} | group]}
      end,
      fn group -> {:cont, Enum.reverse(group), []} end
    )
  end

  property "XN7 no mix of kept text, joiners and addresses leaves an address or a part of it" do
    check all(
            pieces <- list_of(tuple({member_of(@apart ++ @stuck), piece()}), max_length: 8),
            max_runs: 2000
          ) do
      text = Enum.map_join(pieces, fn {joiner, {_, piece}} -> joiner <> piece end)
      notice = %{said: text, case: %{history: [], phases: [], works: []}}
      body = NoticeBody.encode(notice)
      assert String.valid?(body)
      out = JSON.decode!(body)["said"]

      for part <- ["qxz", "qxq", "10.0.0.1"], do: assert({text, out =~ part} == {text, false})

      for group <- groups(pieces) do
        kinds = Enum.map(group, fn {_, {kind, _}} -> kind end)
        # `react@18.hello` is shaped like an address
        dotted? = Enum.any?(group, fn {joiner, _} -> joiner == "." end)

        if :address not in kinds and not dotted? do
          for {_, {:kept, kept}} <- group, do: assert({text, out =~ kept} == {text, true})
        end
      end
    end
  end

  test "XN7 takes them out of 200,000 characters with work that grows with the length, no faster" do
    for {{name, short}, {name, long}} <- Enum.zip(hostile(50_000), hostile(200_000)) do
      {few, _} = work(short)
      {many, out} = work(long)

      # four times the text: 4 times the work, or 16 if it grew with the square. Work and not time, so that a
      # busy machine changes nothing
      assert {name, many / few < 6} == {name, true}

      if name in [:local, :domain], do: assert({name, out} == {name, "[e-mail removed]"})
    end
  end

  defp hostile(size) do
    [
      local: String.duplicate("a", size) <> "@acme.com",
      domain: "ana@" <> String.duplicate("a.", div(size, 2)) <> "com",
      ats: String.duplicate("a@", div(size, 2)),
      dots: "a@" <> String.duplicate(".", size),
      percents: String.duplicate("%25", div(size, 3)),
      quotes: String.duplicate("\"a", div(size, 2)),
      quoted_ats: String.duplicate("\"@acme.com", div(size, 10)),
      addresses: String.duplicate("ana@acme.com/", div(size, 13)),
      invisible: String.duplicate("a\u200B", div(size, 2)) <> "@acme.com",
      amps: String.duplicate("&#", div(size, 2)),
      plain: String.duplicate("a", size)
    ]
  end

  # the reductions of a process of its own, regular expressions included
  defp work(text) do
    fn ->
      {:reductions, before} = Process.info(self(), :reductions)
      out = said(text)
      {:reductions, later} = Process.info(self(), :reductions)
      {later - before, out}
    end
    |> Task.async()
    |> Task.await(60_000)
  end
end
