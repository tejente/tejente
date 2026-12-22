defmodule TejenteWeb.Onboarding do
  @moduledoc """
  The shell of the onboarding of the instance (ON9): the side panel with its three steps and the instance
  account, the step number and the language selector. Each step puts its own content in it. Also the language
  selector itself, which the sign-in page uses too (ON1).
  """
  use TejenteWeb, :html

  alias TejenteWeb.Locale

  @steps 3

  @doc "A button per supported language; the one in use is pressed. `return_to` is the page it is on."
  attr :return_to, :string, required: true

  def language_picker(assigns) do
    assigns = assign(assigns, :current, Gettext.get_locale(TejenteWeb.Gettext))

    ~H"""
    <form id="language-picker" action={~p"/language"} method="post">
      <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
      <input type="hidden" name="return_to" value={@return_to} />
      <div class="cj-lang" role="group" aria-label={gettext("Language")}>
        <button
          :for={{code, name} <- Locale.options()}
          type="submit"
          name="locale"
          value={code}
          lang={code}
          aria-pressed={to_string(code == @current)}
        >
          {name}
        </button>
      </div>
    </form>
    """
  end

  @doc "The page of one step (1 to 3)."
  attr :flash, :map, required: true
  attr :step, :integer, required: true
  attr :email, :string, default: nil
  attr :return_to, :string, required: true
  slot :inner_block, required: true

  def shell(assigns) do
    assigns = assign(assigns, total: @steps, steps: steps())

    ~H"""
    <div class="cj cj-access-page">
      <Layouts.flash_group flash={@flash} />
      <main class="cj-main cj-onboarding-main">
        <div class="cj-onboarding">
          <aside class="cj-split-aside">
            <Layouts.brand class="cj-onboarding-brand" />
            <ol id="onboarding-steps" class="cj-steps">
              <li
                :for={{title, number} <- Enum.with_index(@steps, 1)}
                data-state={state(number, @step)}
                aria-current={number == @step && "step"}
              >
                <span class="cj-step-number" aria-hidden="true">{number}</span>
                <span>
                  <span class="cj-step-state">{state_word(state(number, @step))}</span>
                  <strong>{title}</strong>
                </span>
              </li>
            </ol>
            <div class="cj-split-invite cj-onboarding-account">
              <span>{gettext("Instance account")}</span>
              <strong>{@email}</strong>
              <p>{gettext("Creates and manages networks. It does not enter them.")}</p>
            </div>
          </aside>
          <div class="cj-split-main">
            <div class="cj-onboarding-top">
              <span class="cj-label">
                {gettext("Step %{step} of %{total}", step: @step, total: @total)}
              </span>
              <.language_picker return_to={@return_to} />
            </div>
            {render_slot(@inner_block)}
          </div>
        </div>
      </main>
    </div>
    """
  end

  @doc """
  One row of a list of checks: what is checked, a sentence, what to type when something is wrong, and its
  state with symbol and word.
  """
  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :status, :atom, required: true, values: [:ok, :warning, :blocked, :checking]
  attr :commands, :list, default: []
  slot :inner_block, required: true

  def check_row(assigns) do
    {symbol, word, kind} = mark(assigns.status)
    assigns = assign(assigns, symbol: symbol, word: word, kind: kind)

    ~H"""
    <li id={@id} data-status={@status}>
      <div class="cj-check-body">
        <strong>{@name}</strong>
        <span class="cj-muted">{render_slot(@inner_block)}</span>
        <code :for={command <- @commands} class="cj-check-command">{command}</code>
      </div>
      <span class={["cj-mark px-2 py-0.5 text-xs", @kind]}>{@symbol} {@word}</span>
    </li>
    """
  end

  defp steps,
    do: [
      gettext("Check the system"),
      gettext("Create the first network"),
      gettext("Name its administrator")
    ]

  defp state(number, step) when number < step, do: "done"
  defp state(step, step), do: "now"
  defp state(_, _), do: "pending"

  defp state_word("done"), do: pgettext("onboarding step", "Done")
  defp state_word("now"), do: pgettext("onboarding step", "Now")
  defp state_word("pending"), do: pgettext("onboarding step", "Pending")

  defp mark(:ok), do: {"✓", pgettext("system check", "Correct"), "cj-active"}
  defp mark(:warning), do: {"!", pgettext("system check", "Warning"), "cj-warn"}
  defp mark(:blocked), do: {"!", pgettext("system check", "Error"), "cj-error"}
  defp mark(:checking), do: {"…", pgettext("system check", "Checking"), "cj-todo"}
end
