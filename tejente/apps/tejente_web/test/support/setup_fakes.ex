defmodule TejenteWeb.Test.SetupFakes do
  @moduledoc """
  The probes of the system check (ON5) as a test asks for them. The probes run in processes of their own, so
  what they answer is kept in the application environment; `use!/1` puts it all back after the test.
  """
  alias TejenteWeb.Composition

  @key :setup_fakes

  defmodule Vault do
    @moduledoc false
    def put(_scope, content, _meta) do
      TejenteWeb.Test.SetupFakes.wait()

      if TejenteWeb.Test.SetupFakes.get(:vault) == :cannot_write do
        {:error, :no_space}
      else
        Process.put(__MODULE__, content)
        {:ok, %{ref: "vault_x", fingerprint: "sha256:x"}}
      end
    end

    def get(_scope, _ref) do
      if TejenteWeb.Test.SetupFakes.get(:vault) == :other_content,
        do: %{content: "something else", meta: %{}},
        else: %{content: Process.get(__MODULE__), meta: %{}}
    end

    def purge(_scope), do: :ok
  end

  defmodule Ai do
    @moduledoc false
    def probe(model) do
      case TejenteWeb.Test.SetupFakes.get(model) do
        nil -> :ok
        :disabled -> :disabled
        reason -> {:error, reason}
      end
    end
  end

  @doc "Puts the fakes in place with `answers` (`vault:`, `llm:`, `embedding:`, `database:`, `hold:`,\n  `count:`, a pid told of every run)."
  def use!(answers \\ []) do
    composition = Application.get_env(:tejente_web, Composition)
    database = Application.get_env(:tejente_web, :setup_database)
    set(answers)

    Application.put_env(
      :tejente_web,
      Composition,
      Keyword.merge(composition || [], vault: Vault, ai_probe: Ai)
    )

    Application.put_env(:tejente_web, :setup_database, {__MODULE__, :database})
    # ON39: as after a start of the server, no test mail has been sent yet
    Application.delete_env(:tejente_web, :setup_test_mail)

    ExUnit.Callbacks.on_exit(fn ->
      restore(Composition, composition)
      restore(:setup_database, database)
      Application.delete_env(:tejente_web, @key)
      Application.delete_env(:tejente_web, :setup_test_mail)
    end)
  end

  @doc "Changes what the probes answer."
  def set(answers), do: Application.put_env(:tejente_web, @key, Map.new(answers))

  def get(name), do: Application.get_env(:tejente_web, @key, %{})[name]

  # `database: :kill` takes the whole check down, as nothing in it can rescue
  def database do
    if pid = get(:count), do: send(pid, :check_ran)

    case get(:database) do
      :kill -> Process.exit(self(), :kill)
      answer -> answer || :ok
    end
  end

  # `hold: pid` stops the check until the test sends `:go`
  def wait do
    if pid = get(:hold) do
      send(pid, {:checking, self()})

      # a test that fails before letting it go must not hold the lock of the probes for the others
      receive do
        :go -> :ok
      after
        30_000 -> :ok
      end
    end
  end

  defp restore(key, nil), do: Application.delete_env(:tejente_web, key)
  defp restore(key, value), do: Application.put_env(:tejente_web, key, value)
end
