defmodule TejenteWeb.Test.NoLeakCase do
  @moduledoc """
  What the test files of the no-leak battery share: real connections, the server, a clock they control and the
  comparison of two worlds. The battery is in two files with neighbouring names because it is the slowest of
  the web app and Mix deals the sorted files in turns: each half goes to a different partition of the CI.
  """
  use ExUnit.CaseTemplate

  import TejenteWeb.Test.McpHelpers
  alias TejenteWeb.Composition
  alias TejenteWeb.Test.NoLeakWorld, as: World

  defmodule ControlledClock do
    @moduledoc "The clock of the networks of the battery: it says what the test tells it."
    @behaviour Tejente.Knowledge.Shared.Domain.Ports.Clock
    @key {__MODULE__, :now}

    @impl true
    def now(_scope), do: :persistent_term.get(@key)

    def set(now), do: :persistent_term.put(@key, now)
  end

  @now ~U[2026-12-18 10:00:00Z]

  using do
    quote do
      import TejenteWeb.Test.McpHelpers
      import TejenteWeb.Test.NoLeakCase
      alias TejenteWeb.Test.NoLeakCase.ControlledClock
      alias TejenteWeb.Test.NoLeakWorld, as: World
    end
  end

  setup_all do
    real_connections()
    use_disk_vault()
    start_server()
  end

  setup do
    original = Application.get_env(:tejente_web, Composition)
    ControlledClock.set(@now)

    Application.put_env(
      :tejente_web,
      Composition,
      Keyword.put(original || [], :clock, ControlledClock)
    )

    on_exit(fn -> Application.put_env(:tejente_web, Composition, original || []) end)
  end

  @doc "The time at which every test of the battery starts."
  def now, do: @now

  @doc "Each differing answer as the paths that differ, so a leak is read at a glance."
  def report([]), do: ""

  def report(differences) do
    Enum.map_join(differences, "\n", fn {label, a, b} ->
      "== #{label}\n" <> Enum.map_join(paths(a, b, "") |> Enum.take(6), "\n", &("    " <> &1))
    end) <> "\n\ndiffering: " <> Enum.map_join(differences, ", ", &elem(&1, 0))
  end

  defp paths(a, a, _at), do: []

  defp paths(%{} = a, %{} = b, at),
    do:
      (Map.keys(a) ++ Map.keys(b))
      |> Enum.uniq()
      |> Enum.flat_map(&paths(a[&1], b[&1], "#{at}.#{&1}"))

  defp paths(a, b, at) when is_list(a) and is_list(b) and length(a) == length(b),
    do:
      Enum.zip(a, b)
      |> Enum.with_index()
      |> Enum.flat_map(fn {{x, y}, i} -> paths(x, y, "#{at}[#{i}]") end)

  defp paths(a, b, at), do: ["#{at}: #{brief(a)} | #{brief(b)}"]

  defp brief(v), do: inspect(v, limit: 6, printable_limit: 90) |> String.slice(0, 220)

  @doc "Fails with the paths that differ when the two runs are not the same."
  def same!(a, b) do
    differences = World.differences(a, b)
    assert differences == [], report(differences)
  end

  @doc "A search may show a door where it would not without one; its results and outcome do not change."
  def only_a_door?(label, %{"body" => a} = x, %{"body" => b} = y),
    do:
      label =~ "search" and is_list(a["results"]) and x["error?"] == y["error?"] and
        Map.drop(a, ["doors", "guidance"]) == Map.drop(b, ["doors", "guidance"]) and
        Enum.all?(a["doors"] || [], &(&1["area"] in ~w(comercial direccion)))
end
