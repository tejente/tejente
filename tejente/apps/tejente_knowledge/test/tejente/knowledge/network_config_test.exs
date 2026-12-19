defmodule Tejente.Knowledge.NetworkConfigTest do
  # The configuration file and access control (the
  # `environment` half is `settings_test.exs`, C2). The file is the `network.json` seed.
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Shared.Domain.{NetworkConfig, Scope}
  alias Tejente.Knowledge.Shared.Infrastructure.{ConfigAccessControl, ConfigAreaRegistry}

  @base %{
    "areas" => [
      %{
        "id" => "projects",
        "owner" => "role:partner",
        "policy" => %{"level" => "open", "forbiddenData" => ["email"], "ttl" => "P1Y"}
      },
      %{
        "id" => "bids",
        "parent" => "projects",
        "owner" => "role:partner",
        "policy" => %{"defaultVisibility" => "role:partner"}
      }
    ],
    "actors" => [
      %{"id" => "marta", "kind" => "person", "roles" => ["role:partner"]},
      %{"id" => "pedro", "kind" => "person"},
      %{"id" => "agent:bids", "kind" => "agent", "roles" => ["role:partner"]}
    ]
  }

  defp parse(change), do: @base |> Map.merge(change) |> NetworkConfig.parse()
  defp parse!(config), do: config |> NetworkConfig.parse() |> then(fn {:ok, c} -> c end)

  describe "configuration file" do
    test "ID3 a child area inherits the effective policy of its parent" do
      bids = Enum.at(parse!(@base).areas, 1)

      assert %{
               level: :open,
               ttl: "P1Y",
               forbidden_data: ["email"],
               default_visibility: "role:partner"
             } =
               bids.policy
    end

    defp rejects(change, message) do
      assert {:error, problems} = parse(change)
      assert Enum.any?(problems, &(&1 =~ message)), inspect(problems)
    end

    defp one_area(fields),
      do: %{"areas" => [Map.merge(%{"id" => "a", "owner" => "role:p"}, fields)]}

    test "ID3 rejects a child less restrictive than its parent" do
      child = %{Enum.at(@base["areas"], 1) | "policy" => %{"forbiddenData" => []}}
      rejects(%{"areas" => [hd(@base["areas"]), child]}, ~r/must also forbid email/)
    end

    test "ID3 reads the description of an area, which a child does not inherit" do
      [parent, child] = @base["areas"]
      areas = [Map.put(parent, "description", "What we are working on."), child]

      assert {:ok, %{areas: [a, b]}} = parse(%{"areas" => areas})
      assert a.description == "What we are working on."
      assert b.description == nil
      rejects(one_area(%{"description" => 7}), ~r/description/)
      rejects(one_area(%{"description" => String.duplicate("a", 1001)}), ~r/description/)
    end

    test "NS3 the escalation resolves as the area's own value, else the network's, else the fixed one" do
      own = %{"id" => "own", "owner" => "role:p", "policy" => %{"escalationDeadline" => "P7D"}}
      plain = %{"id" => "plain", "owner" => "role:p"}
      child = %{"id" => "child", "parent" => "own", "owner" => "role:p"}
      areas = [own, plain, child]
      escalation = fn config -> Map.new(config.areas, &{&1.id, &1.policy.escalation_deadline}) end

      # nobody set anything: no value, so WritePolicy.escalation_deadline/1 gives the fixed P14D
      assert %{"own" => "P7D", "plain" => nil, "child" => "P7D"} ==
               escalation.(parse!(%{"areas" => areas}))

      assert Tejente.Knowledge.Shared.Domain.WritePolicy.escalation_deadline(
               Enum.at(parse!(%{"areas" => areas}).areas, 1).policy
             ) == "P14D"

      with_network = parse!(%{"areas" => areas, "defaults" => %{"escalationDeadline" => "P3D"}})
      assert %{"own" => "P7D", "plain" => "P3D", "child" => "P7D"} == escalation.(with_network)
    end

    test "NS3 the network's expiry notice is read, and a bad default is refused" do
      assert parse!(@base).expiry_warning == nil

      assert parse!(Map.put(@base, "defaults", %{"expiryWarning" => "P30D"})).expiry_warning ==
               "P30D"

      rejects(%{"defaults" => %{"expiryWarning" => "soon"}}, ~r/ISO 8601/)
      rejects(%{"defaults" => %{"escalationDeadline" => 3}}, ~r/ISO 8601/)
      rejects(%{"defaults" => %{"color" => "red"}}, ~r/unknown field color/)
    end

    test "PT38 the network's threshold of pointer suggestions is read, and a bad one is refused" do
      defaults = %{"pointerSuggestionThreshold" => 0.9}
      assert parse!(Map.put(@base, "defaults", defaults)).pointer_suggestion_threshold == 0.9

      for bad <- [0, 2, "0.9"] do
        assert {:error, [problem]} =
                 parse(%{"defaults" => %{"pointerSuggestionThreshold" => bad}})

        assert problem =~ "pointerSuggestionThreshold"
      end
    end

    test "ID3 rejects an unknown parent" do
      rejects(one_area(%{"parent" => "x"}), ~r/unknown parent x/)
    end

    test "ID3 rejects an owner that is not a role" do
      rejects(one_area(%{"owner" => "marta"}), ~r/role:site-manager/)
    end

    test "ID3 rejects a duration that is not ISO 8601" do
      rejects(one_area(%{"policy" => %{"ttl" => "6 months"}}), ~r/ISO 8601/)
    end

    test "ID3 rejects a misspelled forbidden data rule" do
      rejects(
        one_area(%{"policy" => %{"forbiddenData" => ["emial"]}}),
        ~r/Unknown forbidden data rule/
      )
    end

    test "ID3 rejects a misspelled field" do
      rejects(one_area(%{"policy" => %{"levle" => "open"}}), ~r/levle/)
    end

    test "ID3 rejects an actor named like a role" do
      rejects(%{"actors" => [%{"id" => "role:x", "kind" => "person"}]}, ~r/actors/)
    end

    test "ID3 rejects two actors with one token" do
      actors =
        for id <- ["a", "b"],
            do: %{"id" => id, "kind" => "person", "tokenSha256" => String.duplicate("0", 64)}

      rejects(%{"actors" => actors}, ~r/same token/)
    end
  end

  describe "access control" do
    setup do
      %{scope: Scope.new("acme", parse!(@base))}
    end

    defp see(scope, actor, area, visibility) do
      {:ok, who} = ConfigAccessControl.resolve(scope, actor)
      ConfigAccessControl.can_see?(scope, who, %{area: area, context: [], visibility: visibility})
    end

    test "ID2 needs both the area and the claim to allow it", %{scope: s} do
      assert see(s, "pedro", "projects", "internal")
      refute see(s, "pedro", "projects", "role:partner")
      # the area is for partners
      refute see(s, "pedro", "bids", "public")
      assert see(s, "marta", "bids", "role:partner")
      refute see(s, "marta", "unknown", "public")
    end

    test "ID2 the owner reads any claim of their area, whatever its audience (ADR-047)", %{
      scope: s
    } do
      # marta owns projects (role:partner): she sees a claim with a foreign audience in her area.
      assert see(s, "marta", "projects", "role:site-manager")
      # pedro is not the owner: the foreign audience still hides it from him.
      refute see(s, "pedro", "projects", "role:site-manager")
    end

    test "ID2 internal is for persons, not agents (ADR-047)", %{scope: s} do
      assert see(s, "pedro", "projects", "internal")
      refute see(s, "agent:bids", "projects", "internal")
    end

    test "ID2 agents decide only by delegation, even with the owner role", %{scope: s} do
      {:ok, marta} = ConfigAccessControl.resolve(s, "marta")
      {:ok, agent} = ConfigAccessControl.resolve(s, "agent:bids")

      assert ConfigAccessControl.can_decide?(s, marta, "projects", "approve")
      refute ConfigAccessControl.can_decide?(s, agent, "projects", "approve")
    end

    test "ID1 refuses unknown actors", %{scope: s} do
      assert {:error, :unknown_actor} = ConfigAccessControl.resolve(s, "nobody")
    end

    test "the registry serves the effective areas and their tree", %{scope: s} do
      assert %{id: "bids", parent: "projects"} = ConfigAreaRegistry.get(s, "bids")
      assert Enum.map(ConfigAreaRegistry.tree(s, "projects"), & &1.id) == ["projects", "bids"]
      assert ConfigAreaRegistry.get(s, "nope") == nil
    end
  end
end
