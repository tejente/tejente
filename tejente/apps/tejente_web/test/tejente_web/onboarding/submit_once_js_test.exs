defmodule TejenteWeb.Onboarding.SubmitOnceJsTest do
  # ON15, ON18: a double click on the forms of step 3 sends them once; run under node on a fake of the page.
  use ExUnit.Case, async: true

  @script Path.expand("../../../assets/js/submit_once.js", __DIR__)
  @node System.find_executable("node")
  if is_nil(@node), do: @moduletag(skip: "node is not installed")

  @check """
  import {submitOnce} from "./submit_once.js"

  const listeners = {}
  const on = name => (type, fun) => { listeners[name + ":" + type] = fun }
  const button = {disabled: false}
  const form = {dataset: {}, matches: () => true, querySelectorAll: () => [button]}
  const document = {addEventListener: on("document"), querySelectorAll: () => [form]}
  submitOnce(document, {addEventListener: on("window")}, fun => fun())

  const send = () => {
    let refused = false
    listeners["document:submit"]({target: form, preventDefault: () => { refused = true }})
    return {refused, disabled: button.disabled}
  }
  const first = send()
  const second = send()
  listeners["window:pageshow"]({})
  const back = {disabled: button.disabled}
  const again = send()
  console.log(JSON.stringify({first, second, back, again}))
  """

  @tag :tmp_dir
  test "ON15 the second submission is refused, and coming back gives the button back", %{
    tmp_dir: dir
  } do
    File.cp!(@script, Path.join(dir, "submit_once.js"))
    File.write!(Path.join(dir, "package.json"), ~s({"type": "module"}))
    File.write!(Path.join(dir, "check.js"), @check)
    {output, 0} = System.cmd(@node, ["check.js"], cd: dir)

    assert Jason.decode!(output) == %{
             "first" => %{"refused" => false, "disabled" => true},
             "second" => %{"refused" => true, "disabled" => true},
             "back" => %{"disabled" => false},
             "again" => %{"refused" => false, "disabled" => true}
           }
  end
end
