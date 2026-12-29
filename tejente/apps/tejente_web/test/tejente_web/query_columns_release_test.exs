defmodule TejenteWeb.QueryColumnsReleaseTest do
  # PF21 (SPRINT-157, ADR-146): the command of the release, with the networks of the `networks` context.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias TejenteWeb.Release

  setup_all do: real_connections()

  test "PF21 fills the rows of every network and says how many" do
    network = create_network("fill-#{System.unique_integer([:positive])}")

    Repo.query!(
      "INSERT INTO knowledge.handoffs (network_id, id, data) VALUES ($1, 'h1', $2)",
      [
        network,
        %{
          "f" => %{
            "sender" => "a",
            "to" => "b",
            "expires_at" => %{"$dt" => "2027-01-01T00:00:00Z"}
          }
        }
      ]
    )

    Repo.query!("UPDATE knowledge.handoffs SET sender = NULL WHERE network_id = $1", [network])

    Repo.query!("UPDATE knowledge.handoffs SET expires_at = NULL WHERE network_id = $1", [network])

    output = capture_io(fn -> assert :ok = Release.fill_query_columns() end)
    assert output =~ ~r/Filled: \d+ handoffs, \d+ works\. Still unfilled: 0\./

    assert %{rows: [["a"]]} =
             Repo.query!("SELECT sender FROM knowledge.handoffs WHERE network_id = $1", [network])

    Repo.query!("DELETE FROM knowledge.handoffs WHERE network_id = $1", [network])
  end
end
