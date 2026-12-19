defmodule TejenteWeb.Operator.Replay do
  @moduledoc """
  Replays questions through `search` and prints the outcome, without recording usage.

  It is the gate of ADR-039: the same list of questions before and after enabling the
  aliases tells whether `weak` moves and whether `none` grows.

  Reads its arguments from the environment so it runs the same way from a script and from a
  release:

    * `TEJENTE_REPLAY_NETWORK` (required)
    * `TEJENTE_REPLAY_ACTOR` (default `admin`)
    * `TEJENTE_REPLAY_FILE` (one question per line, `#` comments; stdin when missing)
    * `TEJENTE_REPLAY_LIMIT` (default 10)

  From a release: `bin/tejente rpc "TejenteWeb.Operator.Replay.run()"`.
  """
  alias Tejente.Knowledge.Search.Application.Search
  alias TejenteWeb.Composition

  @spec run(map()) :: :ok
  def run(env \\ System.get_env()) do
    network = env["TEJENTE_REPLAY_NETWORK"] || raise "Set TEJENTE_REPLAY_NETWORK"
    actor_id = env["TEJENTE_REPLAY_ACTOR"] || "admin"
    limit = int(env["TEJENTE_REPLAY_LIMIT"], 10)

    questions = questions(env["TEJENTE_REPLAY_FILE"])
    d = deps(network)

    actor =
      case d.access.resolve(d.scope, actor_id) do
        {:ok, actor} -> actor
        {:error, reason} -> raise "Unknown actor #{actor_id}: #{inspect(reason)}"
      end

    rows =
      Enum.map(questions, fn question ->
        r = Search.retrieve(d, actor, %{question: question, limit: limit})
        top = Enum.find(r.results, &(&1.state == :active))

        %{
          question: question,
          outcome: outcome(r),
          top: r.top_score,
          best: r.best_candidate,
          winner: top
        }
      end)

    print(rows)
    summary(rows)
  end

  defp deps(network) do
    case Composition.load_config(network) do
      {:ok, config, _status} -> Composition.deps(network, config, caller: %{actor: "operator"})
      {:error, reason} -> raise "Cannot load network #{network}: #{inspect(reason)}"
    end
  end

  defp questions(nil) do
    IO.stream(:stdio, :line) |> Enum.map(&String.trim/1) |> clean()
  end

  defp questions(file) do
    file |> File.read!() |> String.split("\n") |> Enum.map(&String.trim/1) |> clean()
  end

  defp clean(lines), do: Enum.reject(lines, &(&1 == "" or String.starts_with?(&1, "#")))

  defp outcome(%{answered: true}), do: "answered"
  defp outcome(%{outcome: outcome}), do: to_string(outcome)

  defp print(rows) do
    IO.puts(String.pad_trailing("outcome", 9) <> String.pad_trailing("top", 6) <> "question")

    Enum.each(rows, fn row ->
      IO.puts(
        String.pad_trailing(row.outcome, 9) <>
          String.pad_trailing(score(row.top), 6) <>
          String.slice(row.question, 0, 80) <>
          if(row.winner, do: "  → #{String.slice(row.winner.text, 0, 60)}", else: "")
      )
    end)
  end

  defp score(nil), do: "-"
  defp score(value) when is_float(value), do: :erlang.float_to_binary(value, decimals: 2)
  defp score(value), do: to_string(value)

  defp summary(rows) do
    counts = Enum.frequencies_by(rows, & &1.outcome)

    IO.puts(
      "\n#{length(rows)} questions · answered #{counts["answered"] || 0} · " <>
        "weak #{counts["weak"] || 0} · none #{counts["none"] || 0}"
    )
  end

  defp int(nil, default), do: default

  defp int(value, default) do
    case Integer.parse(value) do
      {n, ""} -> n
      _ -> default
    end
  end
end
