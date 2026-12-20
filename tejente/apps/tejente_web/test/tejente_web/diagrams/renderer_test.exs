defmodule TejenteWeb.Diagrams.RendererTest do
  use ExUnit.Case, async: false

  alias TejenteWeb.Diagrams
  alias TejenteWeb.Diagrams.{CaseSheet, Limiter, Renderer, WorkflowSheet}
  alias TejenteWeb.Test.DiagramFixtures, as: F

  defp png(view) do
    {:ok, png} = view |> WorkflowSheet.svg(F.opts()) |> Renderer.render()
    png
  end

  defp size(<<0x89, "PNG\r\n", 0x1A, "\n", _::32, "IHDR", w::32, h::32, _::binary>>), do: {w, h}

  defp renamed(name) do
    [first | rest] = F.linear().phases
    %{F.linear() | phases: [%{first | name: name, next: "Order"} | rest]}
  end

  test "DG5 the text is really drawn, with the committed fonts and no system font" do
    a = png(renamed("Alpha"))
    b = png(renamed("Omega"))
    assert {_, _} = size(a)
    assert a != b
    assert Renderer.font_options()[:skip_system_fonts]
    assert Enum.all?(Renderer.font_options()[:font_files], &File.exists?/1)
  end

  test "DG5 the three weights are different faces" do
    svg = fn weight ->
      ~s|<svg xmlns="http://www.w3.org/2000/svg" width="200" height="40">| <>
        ~s|<text x="0" y="30" font-family="Archivo" font-size="30" font-weight="#{weight}">Weight</text></svg>|
    end

    pngs =
      for weight <- [400, 500, 700] do
        {:ok, png} = Renderer.render(%{svg: svg.(weight), width: 200, height: 40})
        png
      end

    assert length(Enum.uniq(pngs)) == 3
  end

  test "DG6 a phase name holding SVG markup is drawn as text" do
    name = ~s|<image href="/etc/passwd"/>|
    sheet = WorkflowSheet.svg(renamed(name), F.opts())
    refute sheet.svg =~ "<image"
    assert sheet.svg =~ "&lt;image"
    assert {:ok, drawn} = Renderer.render(sheet)
    assert drawn != png(renamed(" "))
  end

  test "DG6 a running case whose current phase name holds a character XML refuses is drawn" do
    case_view = F.running_case()
    name = "Re\u0001view\uFFFF"

    # the name, wherever the template and the steps say it
    rename = fn rename, value ->
      case value do
        "Review" -> name
        %{__struct__: _} -> value
        %{} -> Map.new(value, fn {k, v} -> {k, rename.(rename, v)} end)
        list when is_list(list) -> Enum.map(list, &rename.(rename, &1))
        other -> other
      end
    end

    view = %{
      case_view
      | phase: name,
        diagram: rename.(rename, case_view.diagram),
        steps: rename.(rename, case_view.steps)
    }

    sheet = CaseSheet.svg(view, F.opts())
    assert sheet.svg =~ ~s|data-current="Review"|
    assert {:ok, <<0x89, "PNG", _::binary>>} = Renderer.render(sheet)
  end

  test "DG7 a picture above the cap is refused by the renderer" do
    assert {:error, %{code: :too_large}} =
             Renderer.render(%{svg: "<svg/>", width: 100_000, height: 100_000})
  end

  test "DG7 thirty phases with long texts fit the cap, cut and saying so" do
    sheet = Diagrams.fit(&WorkflowSheet.svg(F.long(), F.opts(max_lines: &1)))
    assert sheet.width * sheet.zoom <= Renderer.max_side()
    assert sheet.height * sheet.zoom <= Renderer.max_side()
    assert sheet.width * sheet.height * sheet.zoom * sheet.zoom <= Renderer.max_pixels()
    assert sheet.cut?
    assert sheet.svg =~ "Long texts are cut to fit the picture"

    {micros, {:ok, png}} = :timer.tc(fn -> Renderer.render(sheet) end)
    {w, h} = size(png)
    assert w * h <= Renderer.max_pixels()
    IO.puts("\n30 phases: #{w}x#{h} px, #{byte_size(png)} bytes, #{div(micros, 1000)} ms")
  end

  test "DG7 the largest case fits the cap too, leaving old visits out and saying so" do
    sheet = Diagrams.fit(&CaseSheet.svg(F.long_case(), F.opts(max_lines: &1)))
    assert sheet.cut?
    assert sheet.svg =~ "earlier visits not shown"
    assert sheet.svg =~ "and 80 more"

    {micros, {:ok, png}} = :timer.tc(fn -> Renderer.render(sheet) end)
    {w, h} = size(png)
    assert w <= Renderer.max_side() and h <= Renderer.max_side()
    IO.puts("\nlargest case: #{w}x#{h} px, #{byte_size(png)} bytes, #{div(micros, 1000)} ms")
  end

  test "DG7 a short workflow is drawn whole, at twice the size" do
    sheet = Diagrams.fit(&WorkflowSheet.svg(F.linear(), F.opts(max_lines: &1)))
    refute sheet.cut?
    assert sheet.zoom == 2.0
    refute sheet.svg =~ "Long texts are cut"
  end

  test "DG8 at most two renders at a time; the next waits and is refused after the timeout" do
    test = self()

    holders =
      for _ <- 1..2 do
        spawn_link(fn ->
          Limiter.run(fn ->
            send(test, :holding)
            receive do: (:go -> :ok)
          end)
        end)
      end

    assert_receive :holding
    assert_receive :holding

    assert {:error, %{code: :render_busy}} = Limiter.run(fn -> :never end, 50)

    waiting = Task.async(fn -> Limiter.run(fn -> :done end, 5_000) end)
    Enum.each(holders, &send(&1, :go))
    assert Task.await(waiting) == :done
  end

  test "DG8 a render that dies gives its place back" do
    for _ <- 1..3 do
      {pid, ref} = spawn_monitor(fn -> Limiter.run(fn -> exit(:boom) end) end)
      assert_receive {:DOWN, ^ref, :process, ^pid, :boom}
    end

    assert Limiter.run(fn -> :free end, 100) == :free
  end
end
