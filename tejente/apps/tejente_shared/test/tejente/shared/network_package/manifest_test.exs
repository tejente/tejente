defmodule Tejente.Shared.NetworkPackage.ManifestTest do
  use ExUnit.Case, async: true

  alias Tejente.Shared.NetworkPackage.Manifest

  @sha String.duplicate("a", 64)
  @known ["knowledge.claims"]

  defp manifest(changes) do
    Map.merge(
      %{
        "formatVersion" => 1,
        "tejenteVersion" => "0.14.0",
        "network" => %{"id" => "acme", "name" => "Acme"},
        "createdAt" => "2027-01-01T10:00:00Z",
        "collections" => %{"knowledge.claims" => 2},
        "entries" => [
          %{"path" => "data/knowledge.claims.jsonl", "size" => 3, "sha256" => @sha},
          %{"path" => "files/" <> @sha, "size" => 1, "sha256" => @sha}
        ]
      },
      changes
    )
  end

  defp parse(changes), do: Manifest.parse(JSON.encode!(manifest(changes)), @known)

  test "NP5 a manifest says the format, the version, the network, the date, the counts and each entry" do
    assert {:ok, m} = parse(%{})
    assert m.format_version == 1
    assert m.tejente_version == "0.14.0"
    assert m.network == %{id: "acme", name: "Acme"}
    assert m.created_at == ~U[2027-01-01 10:00:00Z]
    assert m.collections == %{"knowledge.claims" => 2}
    assert m.entries["files/" <> @sha] == %{size: 1, sha256: @sha}
  end

  test "NP5 what the writer encodes is read back the same" do
    {:ok, m} = parse(%{})
    assert m |> Manifest.encode() |> Manifest.parse(@known) == {:ok, m}
  end

  test "NP6 a newer format is refused with its number, whatever else it says" do
    assert parse(%{"formatVersion" => 2, "entries" => "something else"}) ==
             {:error, {:newer_format, 2}}
  end

  test "NP5 a manifest that is not one is refused" do
    entry = %{"path" => "data/knowledge.claims.jsonl", "size" => 3, "sha256" => @sha}

    for changes <- [
          %{"formatVersion" => "1"},
          %{"formatVersion" => 0},
          %{"tejenteVersion" => 3},
          %{"network" => %{"id" => ""}},
          %{"createdAt" => "yesterday"},
          %{"collections" => %{"knowledge.claims" => -1}},
          %{"collections" => %{}},
          %{"entries" => [entry, entry]},
          %{"entries" => [%{entry | "size" => -1}]},
          %{"entries" => [%{entry | "sha256" => "xyz"}]},
          %{"entries" => [%{entry | "path" => "../x"}]},
          %{"entries" => [%{entry | "path" => "files/" <> String.duplicate("b", 64)}]}
        ] do
      assert {:error, {:bad_manifest, _}} = parse(changes), inspect(changes)
    end

    assert {:error, {:bad_manifest, _}} = Manifest.parse("not json", @known)
    assert {:error, {:bad_manifest, _}} = Manifest.parse("[]", @known)
  end

  test "NP12 a collection nobody knows is refused" do
    entry = %{"path" => "data/knowledge.secrets.jsonl", "size" => 3, "sha256" => @sha}

    assert parse(%{"collections" => %{"knowledge.secrets" => 0}, "entries" => [entry]}) ==
             {:error, {:unknown_collection, "knowledge.secrets"}}
  end
end
