defmodule TejenteWeb.CajetinTest do
  # WB3: the components of the web. Every state has a symbol and a word; a claim always has its strip.
  use ExUnit.Case, async: true

  # the words of these tests are Spanish: fix the language of the process (I18N3)
  setup do
    Gettext.put_locale(TejenteWeb.Gettext, "es")
    :ok
  end

  import Phoenix.Component
  import Phoenix.LiveViewTest

  alias TejenteWeb.Cajetin

  @claim %{
    id: "claim_1",
    text: "En fachadas ventiladas de zona B usamos 8 cm de lana mineral.",
    state: :active,
    owner: "Jefatura de obra",
    source: "Acta de obra, 4 dic 2026",
    valid_until: "11 dic 2027"
  }

  test "WB3 every state has a symbol and a word, never colour alone" do
    for {state, symbol, word} <- [
          {:active, "✓", "activa"},
          {:suspect, "!", "sospechosa"},
          {:disputed, "!", "en disputa"},
          {:proposed, "○", "propuesta"},
          {:expired, "–", "caducada"}
        ] do
      html = render_component(&Cajetin.state_mark/1, state: state)
      assert html =~ symbol
      assert html =~ word
    end
  end

  test "WB3 a claim is never shown without its strip: state, owner, source and expiry" do
    html = render_component(&Cajetin.claim_block/1, claim: @claim)

    assert html =~ @claim.text
    for label <- ["Estado", "Responde", "Fuente", "Caduca"], do: assert(html =~ label)
    assert html =~ "Jefatura de obra"
    assert html =~ "11 dic 2027"
  end

  test "WB3 a suspect claim says why" do
    html =
      render_component(&Cajetin.claim_block/1,
        claim: %{@claim | state: :suspect},
        reason: "El límite del que depende cambió"
      )

    assert html =~ "Motivo"
    assert html =~ "El límite del que depende cambió"
  end

  test "WB3 a field shows its error with a mark and a role" do
    assigns = %{}

    html =
      rendered_to_string(~H"""
      <Cajetin.field id="e" name="email" label="Correo" error="No reconocido" />
      """)

    assert html =~ ~s(role="alert")
    assert html =~ "! No reconocido"
    assert html =~ ~s(for="e")
  end

  describe "list pieces (UX2)" do
    test "UX2 the search box is a labelled search input" do
      html =
        render_component(&Cajetin.search_box/1,
          id: "q",
          name: "f[q]",
          label: "Buscar",
          value: "lana"
        )

      assert html =~ ~s(type="search")
      assert html =~ ~s(for="q")
      assert html =~ ~s(value="lana")
    end

    test "UX2 the count line writes singular and plural, with one removable chip per filter" do
      one = render_component(&Cajetin.count_line/1, text: "1 trabajo")
      assert one =~ "1 trabajo<"
      refute one =~ "Quitar filtros"

      html =
        render_component(&Cajetin.count_line/1,
          text: "#{Cajetin.number(1320)} trabajos",
          chips: [%{label: "Urgente", path: "/work?q=x"}],
          clear_path: "/work"
        )

      assert html =~ "1.320 trabajos"
      assert html =~ ~s(aria-label="Quitar el filtro Urgente")
      assert html =~ ~s(href="/work?q=x")
      assert html =~ "Quitar filtros"
    end

    test "UX2 a count is written with the separators of the language" do
      assert Cajetin.number(1320) == "1.320"
      Gettext.put_locale(TejenteWeb.Gettext, "en")
      assert Cajetin.number(1320) == "1,320"
    end

    test "UX2 a row says whether it is open and shows its detail only then" do
      assigns = %{}

      closed =
        rendered_to_string(~H"""
        <Cajetin.list_row id="a" open={false}>
          <:summary>Resumen</:summary>
          Detalle
        </Cajetin.list_row>
        """)

      assert closed =~ ~s(aria-expanded="false")
      refute closed =~ "Detalle"

      open =
        rendered_to_string(~H"""
        <Cajetin.list_row id="a" open={true}>
          <:summary>Resumen</:summary>
          Detalle
        </Cajetin.list_row>
        """)

      assert open =~ ~s(aria-expanded="true")
      assert open =~ "Detalle"
    end

    test "UX2 «Ver 20 más» appears only while there is more" do
      more = render_component(&Cajetin.more_button/1, shown: 20, total: 23, more: true)
      assert more =~ "Ver 20 más"
      assert more =~ "Mostrando 20 de 23"

      done = render_component(&Cajetin.more_button/1, shown: 23, total: 23, more: false)
      refute done =~ "Ver 20 más"
      assert done =~ "Mostrando 23 de 23"
    end
  end

  describe "sentence" do
    import Phoenix.Component
    import Phoenix.LiveViewTest

    test "I18N one translated sentence holds its link wherever the language puts it" do
      assigns = %{}

      html =
        rendered_to_string(~H"""
        <Cajetin.sentence text="Try fewer words or %{link}, then %{code}.">
          <:part name="link"><a href="/x">ask</a></:part>
          <:part name="code"><code>y</code></:part>
        </Cajetin.sentence>
        """)

      assert html =~ ~s(<a phx-r href="/x">ask</a>, then <code phx-r>y</code>.)

      assert html |> LazyHTML.from_fragment() |> LazyHTML.text() ==
               "Try fewer words or ask, then y."
    end
  end
end
