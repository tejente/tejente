defmodule TejenteWeb.LegalAcceptance do
  @moduledoc """
  LT13-LT17: what a person accepts of the legal texts. A form that creates an account carries a mark of what it
  showed (`number:language:hash`); the notice carries the number and the language. Neither is taken as said: the
  server works the texts out again from the language and stores only what it worked out, if it is what was shown.
  """
  alias Tejente.Accounts.LegalTexts.Application.{AcceptLegalTexts, PendingAcceptance}
  alias TejenteWeb.{Legal, Locale}

  @type accepted :: %{number: pos_integer() | nil, hash: String.t(), locale: String.t()}

  @doc "The publication in force, when the person of `actor` has not accepted it; else nil."
  def pending(actor) do
    {:ok, number} = PendingAcceptance.run(%{actor: actor})
    number
  end

  @doc "The mark of the texts a reader of `locale` is shown now."
  @spec mark(String.t()) :: String.t()
  def mark(locale) do
    %{number: number, hash: hash} = Legal.shown(locale)
    "#{number}:#{locale}:#{hash}"
  end

  @doc "What a form showed, if it is still what is in force; `:changed` for anything else."
  @spec check(term()) :: {:ok, accepted()} | :changed
  def check(mark) when is_binary(mark) do
    with [_, locale, _] <- String.split(mark, ":"),
         {:ok, shown} <- worked_out(locale),
         true <- mark == "#{shown.number}:#{locale}:#{shown.hash}" do
      {:ok, shown}
    else
      _ -> :changed
    end
  end

  def check(_mark), do: :changed

  @doc "LT16: accepts publication `number` as it was shown in `locale`, both as the request carried them."
  @spec accept(Tejente.Shared.Actor.t(), term(), term()) :: :ok | {:error, term()}
  def accept(actor, number, locale) do
    with {:ok, %{number: current} = shown} <- worked_out(locale),
         true <- current != nil and number == Integer.to_string(current) do
      AcceptLegalTexts.run(Map.put(shown, :actor, actor))
    else
      _ -> {:error, :changed}
    end
  end

  defp worked_out(locale) do
    if locale in Locale.supported() do
      %{number: number, hash: hash} = Legal.shown(locale)
      {:ok, %{number: number, hash: hash, locale: locale}}
    else
      :changed
    end
  end
end
