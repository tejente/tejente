defmodule TejenteWeb.Diagrams.OutlineTest do
  use ExUnit.Case, async: true

  alias TejenteWeb.Diagrams
  alias TejenteWeb.Diagrams.{AreasSheet, PendingSheet}
  alias TejenteWeb.Test.DiagramFixtures, as: F

  # the words of each node, in the order drawn
  defp nodes(%{svg: svg}) do
    for [key, body] <-
          Regex.scan(~r|<g data-node="([^"]*)"[^>]*>(.*?)</g>|s, svg, capture: :all_but_first) do
      {key,
       ~r|<text[^>]*>(.*?)</text>|s
       |> Regex.scan(body, capture: :all_but_first)
       |> Enum.map_join("\n", &hd/1)}
    end
  end

  defp words(%{svg: svg}),
    do:
      ~r|<text[^>]*>(.*?)</text>|s
      |> Regex.scan(svg, capture: :all_but_first)
      |> Enum.map_join("\n", &hd/1)

  test "DG14 each area carries its owner and the three counts, sub-areas under their area" do
    sheet = AreasSheet.svg(F.area_map(), F.opts())
    nodes = nodes(sheet)

    assert Enum.map(nodes, &elem(&1, 0)) == ~w(delivery returns offers orphan payroll)
    nodes = Map.new(nodes)

    assert nodes["delivery"] =~ "Owner: Ana Ruiz"
    assert nodes["delivery"] =~ "3 active claims · 1 open gap · 2 open works"
    assert nodes["delivery"] =~ "How we ship what was sold."
    assert nodes["offers"] =~ "Owner: Sales lead"
    assert nodes["returns"] =~ "1 active claim · 2 suspect claims · 0 open gaps · 0 open works"

    assert sheet.svg =~ ~r|data-node="returns" data-parent="delivery"|
    # a parent that is not listed is not named
    refute sheet.svg =~ "secret"
    refute sheet.svg =~ ~r|data-node="orphan" data-parent|
  end

  test "DG14 a door carries its name and owner and nothing else" do
    door = F.area_map() |> AreasSheet.svg(F.opts()) |> nodes() |> Map.new() |> Map.get("payroll")
    assert door == "payroll\nOwner: Marta Vidal"
  end

  test "DG15 without the count of works it is not said" do
    map = F.area_map()

    areas =
      Enum.map(map.areas, fn a -> Map.update(a, :counts, nil, &Map.delete(&1, :open_works)) end)

    areas = Enum.map(areas, fn a -> if a.counts, do: a, else: Map.delete(a, :counts) end)
    text = words(AreasSheet.svg(%{map | areas: areas}, F.opts()))

    refute text =~ "open work"
    assert text =~ "1 open gap"
  end

  test "DG14 a map in Spanish, and an empty one that says so" do
    Gettext.with_locale(TejenteWeb.Gettext, "es", fn ->
      text = words(AreasSheet.svg(F.area_map(), F.opts()))
      assert text =~ "Responsable del área: Ana Ruiz"
      refute text =~ "Owner:"
    end)

    assert words(AreasSheet.svg(%{id: nil, areas: []}, F.opts())) =~ "No areas to show"
  end

  test "DG14 a large map stays under the cap and says what it leaves out" do
    sheet = Diagrams.fit(&AreasSheet.svg(F.big_map(300), F.opts(max_lines: &1)))

    assert sheet.zoom >= 1.0
    assert words(sheet) =~ "210 more areas are not shown"
    assert words(sheet) =~ "Long texts are cut to fit the picture"
  end

  test "DG16 the items grouped by type, what blocks first, with all their detail" do
    sheet = PendingSheet.svg(F.tray(), F.opts())

    assert Enum.map(nodes(sheet), &elem(&1, 0)) ==
             ~w(group-handoff handoff_1 group-work work_1 group-work work_2)

    text = words(sheet)
    assert text =~ "Waiting for Marta Vidal · laptop"
    assert text =~ "3 items"
    assert text =~ "Handoffs (1) · blocks others"
    assert text =~ "Works (1) · expires"
    assert text =~ "Handoff from Pedro Soler"
    assert text =~ "Look at the Acme offer"
    assert text =~ "offers · since 2026-12-12 · due 2026-12-15"
    assert text =~ "Closes with: handoff ack"
    refute text =~ "not shown"
  end

  test "DG16 the labels are in the language asked, what people wrote is not" do
    Gettext.with_locale(TejenteWeb.Gettext, "es", fn ->
      text = words(PendingSheet.svg(F.tray(), F.opts()))
      assert text =~ "Handoff de Pedro Soler"
      assert text =~ "Look at the Acme offer"
      assert text =~ "Se cierra con: handoff ack"
    end)
  end

  test "DG16 above a page it says how many are left out, and the hundred fit" do
    sheet = Diagrams.fit(&PendingSheet.svg(F.big_tray(100, 117), F.opts(max_lines: &1)))

    assert sheet.zoom >= 1.0
    assert words(sheet) =~ "17 more items are not shown"
    assert Enum.count(nodes(sheet), fn {key, _} -> String.starts_with?(key, "work_") end) == 100
  end

  test "DG16 nothing pending says so" do
    tray = %{who: "marta", key: nil, totals: %{total: 0}, groups: []}
    assert words(PendingSheet.svg(tray, F.opts())) =~ "Nothing pending"
  end

  test "DG6 what people wrote is only text, in elements and in attributes" do
    evil = ~s|<script>"x"&'|

    map = %{
      id: nil,
      areas: [
        %{id: evil, parent: nil, level: 0, owner: evil, description: evil},
        %{id: "child", parent: evil, level: 1, owner: evil}
      ]
    }

    tray = F.tray()
    [group | _] = tray.groups
    [item] = group.items

    item = %{
      item
      | id: evil,
        area: evil,
        view: %{label: :handoff, text: evil <> <<1>>, by: evil},
        closes_with: %{tool: evil, action: evil}
    }

    tray = %{tray | key: evil, groups: [%{group | items: [item]}]}

    for sheet <- [AreasSheet.svg(map, F.opts()), PendingSheet.svg(tray, F.opts())] do
      refute sheet.svg =~ "<script"
      refute sheet.svg =~ <<1>>
      assert sheet.svg =~ "&lt;script&gt;"
      assert {:ok, _} = TejenteWeb.Diagrams.Renderer.render(sheet)
    end
  end
end
