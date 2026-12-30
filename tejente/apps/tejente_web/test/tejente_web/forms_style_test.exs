defmodule TejenteWeb.FormsStyleTest do
  # FM34, FM74: rules of the stylesheet that the pages of the forms rest on.
  use ExUnit.Case, async: true

  @css File.read!(Path.expand("../../assets/css/app.css", __DIR__))

  defp rules(selector),
    do:
      ~r/^#{Regex.escape(selector)} \{([^}]*)\}/m
      |> Regex.scan(@css, capture: :all_but_first)
      |> List.flatten()

  test "FM34 a ghost button that is a link is not white on white" do
    assert [rule] = rules(".cj a.cj-btn-ghost")
    assert rule =~ "color: var(--cj-action)"
    assert [hover] = rules(".cj a.cj-btn-ghost:hover")
    assert hover =~ "color: var(--cj-action-hover)"
  end

  test "FM34 the forms leave the row of other pages as it was, and stack their own" do
    assert rules(".cj-form-row") == [
             " display: flex; gap: 16px; align-items: flex-end; flex-wrap: wrap; "
           ]

    assert [entry] = rules(".cj-entry-row")
    assert entry =~ "grid-template-columns: minmax(0, 1fr)"
    assert entry =~ "justify-items: start"
  end

  test "FM34 only the span around what a person wrote keeps its lines" do
    assert [text] = rules(".cj-form-text")
    refute text =~ "white-space"
    assert rules(".cj-form-lines") == [" white-space: pre-line; "]
  end
end
