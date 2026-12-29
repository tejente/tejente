defmodule TejenteWeb.Test.RecordingSender do
  @moduledoc """
  The sender of external systems in tests of the screens: it calls nothing, tells the test what it would send
  (`{:external_message, message}`) and answers what the test set. For `async: false` modules only.
  """
  @behaviour Tejente.Knowledge.ExternalSystems.Domain.Sender

  alias TejenteWeb.Composition

  @doc "Makes it the sender of every network until the test ends, answering 200."
  def use_in_test do
    previous = Application.get_env(:tejente_web, Composition)

    ExUnit.Callbacks.on_exit(fn ->
      Application.delete_env(:tejente_web, __MODULE__)

      if previous,
        do: Application.put_env(:tejente_web, Composition, previous),
        else: Application.delete_env(:tejente_web, Composition)
    end)

    Application.put_env(
      :tejente_web,
      Composition,
      Keyword.put(previous || [], :webhooks, __MODULE__)
    )

    Application.put_env(:tejente_web, __MODULE__, %{test: self(), answer: {:ok, 200}})
  end

  @doc "What it answers; a function is called while the message is out, and its result is the answer."
  def answer(answer) do
    state = Application.fetch_env!(:tejente_web, __MODULE__)
    Application.put_env(:tejente_web, __MODULE__, %{state | answer: answer})
  end

  @impl true
  def accepts?(_scope, url), do: String.starts_with?(url, "https://")

  @impl true
  def deliver(_scope, message) do
    %{test: test, answer: answer} = Application.fetch_env!(:tejente_web, __MODULE__)
    send(test, {:external_message, message})
    if is_function(answer), do: answer.(), else: answer
  end
end
