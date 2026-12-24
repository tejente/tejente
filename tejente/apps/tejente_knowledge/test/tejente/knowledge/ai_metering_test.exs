defmodule Tejente.Knowledge.AiMeteringTest do
  @moduledoc "AI1–AI3, AI6, AI8 (ADR-048): the cost log, its reports and the budgets."
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Application.{AiCosts, ClearAiBudget, SetAiBudget}
  alias Tejente.Knowledge.Shared.Domain.{AiBudget, Scope}
  alias Tejente.Knowledge.Shared.Infrastructure.{EctoAiUsageLog, Sql}
  alias Tejente.Knowledge.Test.Postgres
  alias Tejente.Shared.Actor

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    Postgres.empty!()
    %{acme: Scope.new("acme"), globex: Scope.new("globex")}
  end

  defp entry(overrides \\ %{}) do
    Map.merge(
      %{
        at: ~U[2026-12-10 10:00:00Z],
        kind: "chat",
        operation: "extract-claims/3",
        model: "anthropic/claude-haiku-5.5",
        prompt_tokens: 100,
        completion_tokens: 20,
        total_tokens: 120,
        cached_tokens: 0,
        cost: Decimal.new("0.0012"),
        cost_source: "provider",
        status: "ok",
        actor_id: "eva"
      },
      overrides
    )
  end

  defp filters(overrides \\ %{}) do
    AiCosts.window(Map.merge(%{range: :month, now: ~U[2026-12-13 12:00:00Z]}, overrides))
  end

  defp seed do
    :ok = EctoAiUsageLog.record(Scope.new("acme"), entry())

    :ok =
      EctoAiUsageLog.record(
        Scope.new("globex"),
        entry(%{cost: Decimal.new("0.5"), actor_id: "luis"})
      )

    :ok =
      EctoAiUsageLog.record(
        nil,
        entry(%{
          kind: "embedding",
          operation: "embedding:probe",
          cost: Decimal.new("0.0001"),
          actor_id: nil
        })
      )
  end

  describe "AI7 and AI8 the cost of a document" do
    defp doc_entry(overrides),
      do:
        entry(
          Map.merge(
            %{
              document_id: "document_1",
              document_version: 1,
              job_id: "import_1",
              area: "projects"
            },
            overrides
          )
        )

    defp seed_documents do
      acme = Scope.new("acme")
      :ok = EctoAiUsageLog.record(acme, doc_entry(%{cost: Decimal.new("0.10")}))

      :ok =
        EctoAiUsageLog.record(
          acme,
          doc_entry(%{cost: Decimal.new("0.20"), operation: "claim-questions/1"})
        )

      :ok =
        EctoAiUsageLog.record(
          acme,
          doc_entry(%{
            kind: "embedding",
            operation: "embedding:document",
            cost: Decimal.new("0.03")
          })
        )

      :ok =
        EctoAiUsageLog.record(
          acme,
          doc_entry(%{status: "error", cost: Decimal.new("0"), cost_source: "none"})
        )

      :ok =
        EctoAiUsageLog.record(
          acme,
          doc_entry(%{document_version: 2, job_id: "import_2", cost: Decimal.new("0.50")})
        )

      :ok =
        EctoAiUsageLog.record(
          acme,
          doc_entry(%{
            document_id: "document_2",
            job_id: "import_3",
            area: "building",
            cost: Decimal.new("1")
          })
        )

      # a call that belongs to no document, and another network's call for the same id
      :ok = EctoAiUsageLog.record(acme, entry(%{cost: Decimal.new("9")}))
      :ok = EctoAiUsageLog.record(Scope.new("globex"), doc_entry(%{cost: Decimal.new("7")}))
      acme
    end

    test "the cost of a document is the sum of its calls, split by kind and operation", %{} do
      acme = seed_documents()
      r = EctoAiUsageLog.document_cost(acme, %{document_id: "document_1"})

      assert Decimal.equal?(r.total.cost, Decimal.new("0.83"))
      assert r.total.calls == 5
      assert r.total.failed == 1
      assert Decimal.equal?(r.by_kind["chat"].cost, Decimal.new("0.80"))
      assert Decimal.equal?(r.by_kind["embedding"].cost, Decimal.new("0.03"))

      assert Enum.any?(r.by_operation, &(&1.operation == "claim-questions/1" and &1.calls == 1))

      # matches the sensors: the same rows summed straight from the log
      [[sum]] =
        Sql.instance_rows(
          "SELECT sum(cost) FROM knowledge.ai_usage_log WHERE network_id = 'acme' AND document_id = 'document_1'",
          []
        )

      assert Decimal.equal?(r.total.cost, sum)
    end

    test "a version, an area and another network's rows are told apart", %{} do
      acme = seed_documents()
      v2 = EctoAiUsageLog.document_cost(acme, %{document_id: "document_1", version: 2})
      assert Decimal.equal?(v2.total.cost, Decimal.new("0.50"))

      area = EctoAiUsageLog.document_cost(acme, %{area: "building"})
      assert Decimal.equal?(area.total.cost, Decimal.new("1"))

      none = EctoAiUsageLog.document_cost(acme, %{document_id: "nope"})
      assert none.total.calls == 0 and Decimal.equal?(none.total.cost, 0)
    end

    test "AI8 reading the cost of a document needs the network cost permission", %{} do
      acme = seed_documents()
      reader = Actor.user("reader", ["knowledge.ai_cost.read_network"])
      nobody = Actor.user("nobody", [])

      assert {:ok, %{total: %{calls: 5}}} =
               AiCosts.document_cost(reader, acme, %{document_id: "document_1"})

      assert {:error, {:forbidden, _}} =
               AiCosts.document_cost(nobody, acme, %{document_id: "document_1"})
    end

    test "job_costs gives each import its total and its split by kind", %{} do
      acme = seed_documents()
      costs = EctoAiUsageLog.job_costs(acme, ["import_1", "import_2", "import_9"])

      assert Decimal.equal?(costs["import_1"].cost, Decimal.new("0.33"))
      assert Decimal.equal?(costs["import_1"].by_kind["embedding"], Decimal.new("0.03"))
      assert Decimal.equal?(costs["import_2"].cost, Decimal.new("0.50"))
      refute Map.has_key?(costs, "import_9")
    end
  end

  describe "AI1 recording" do
    test "records every call with its network, actor, key, tokens and provider cost" do
      seed()

      report = EctoAiUsageLog.report(filters())

      assert report.totals.calls == 3
      assert Decimal.equal?(report.totals.cost, Decimal.new("0.5013"))
      assert Enum.any?(report.networks, &(&1.network_id == "acme"))
      assert Enum.any?(report.networks, &(&1.network_id == nil))
    end

    test "a key is kept by id and by the name it had at call time" do
      :ok =
        EctoAiUsageLog.record(
          Scope.new("acme"),
          entry(%{api_key_id: "key_1", api_key_name: "mcp-eva"})
        )

      report = EctoAiUsageLog.report_network(Scope.new("acme"), filters())
      assert [%{api_key_id: "key_1", api_key_name: "mcp-eva", origin: :key}] = report.keys
    end

    test "GP12 a judgement of the answer judge is recorded as kind decision, with its cost, actor and area" do
      :ok =
        EctoAiUsageLog.record(
          Scope.new("acme"),
          entry(%{
            kind: "decision",
            operation: "judge_answer",
            model: "liquid/d1.3",
            cost: Decimal.new("0.0004"),
            area: "projects"
          })
        )

      report = EctoAiUsageLog.report(filters())

      assert %{kind: "decision", operation: "judge_answer", actor_id: "eva"} = hd(report.recent)

      assert [["projects", "decision"]] =
               Sql.rows(
                 "SELECT area, kind FROM knowledge.ai_usage_log WHERE network_id = $1 AND operation = 'judge_answer'",
                 ["acme"]
               )

      assert Decimal.equal?(report.totals.cost, Decimal.new("0.0004"))
    end

    test "an instance call has no network and no actor" do
      :ok =
        EctoAiUsageLog.record(
          nil,
          entry(%{kind: "embedding", operation: "embedding:probe", actor_id: nil})
        )

      report = EctoAiUsageLog.report(filters())
      assert %{network_id: nil, actor_id: nil} = hd(report.recent)
    end

    test "without a usage log configured, OpenRouter still answers (metering is off)" do
      # The adapter is injected in production through runtime.exs; here the unit tests of
      # OpenRouter run with it off and never touch the database.
      assert is_nil(
               Application.get_env(
                 :tejente_knowledge,
                 Tejente.Knowledge.Shared.Infrastructure.OpenRouter,
                 []
               )[
                 :usage_log
               ]
             )
    end
  end

  describe "AIK5 which key paid" do
    test "AIK5 each row keeps it, and one that does not say it was paid by the instance" do
      :ok = EctoAiUsageLog.record(Scope.new("acme"), entry(%{key_source: "network"}))
      :ok = EctoAiUsageLog.record(Scope.new("acme"), entry())

      # as the previous version writes it, and as the rows that were there
      Sql.run(
        "INSERT INTO knowledge.ai_usage_log (network_id, at, kind, operation, model, cost, cost_source, status) " <>
          "VALUES ($1, now(), 'chat', 'x', 'm', 0, 'none', 'ok')",
        ["acme"]
      )

      assert [["network"], ["instance"], ["instance"]] =
               Sql.rows(
                 "SELECT key_source FROM knowledge.ai_usage_log WHERE network_id = $1 ORDER BY seq",
                 ["acme"]
               )
    end
  end

  describe "AIK5 what the instance pays" do
    setup do
      for {cost, source} <- [{"3.0", "instance"}, {"40.0", "network"}] do
        :ok =
          EctoAiUsageLog.record(
            Scope.new("acme"),
            entry(%{cost: Decimal.new(cost), key_source: source})
          )
      end

      :ok = EctoAiUsageLog.record(Scope.new("globex"), entry(%{cost: Decimal.new("1.0")}))

      :ok =
        EctoAiUsageLog.save_budget(%AiBudget{
          network_id: "acme",
          monthly_limit: 10.0,
          alert_at: 0.8,
          updated_at: ~U[2026-12-01 00:00:00Z],
          updated_by: "admin"
        })
    end

    test "AIK5 AI5 the budget counts only the key of the instance, in both reports" do
      %{budgets: [instance]} = EctoAiUsageLog.report(filters())
      %{budget: network} = EctoAiUsageLog.report_network(Scope.new("acme"), filters())

      for budget <- [instance, network] do
        assert Decimal.equal?(budget.spent_month, "3.0")
        assert budget.status == :ok
      end
    end

    test "AIK5 the totals tell apart what each network paid with its own key" do
      report = EctoAiUsageLog.report(filters())
      assert Decimal.equal?(report.totals.cost, "44.0")
      assert Decimal.equal?(report.totals.own_key_cost, "40.0")

      own = Map.new(report.networks, &{&1.network_id, Decimal.to_float(&1.own_key_cost)})
      assert own == %{"acme" => 40.0, "globex" => 0.0}

      acme = EctoAiUsageLog.report_network(Scope.new("acme"), filters())
      assert Decimal.equal?(acme.totals.cost, "43.0")
      assert Decimal.equal?(acme.totals.own_key_cost, "40.0")
      assert Enum.map(acme.recent, & &1.key_source) == ["network", "instance"]
    end
  end

  describe "AI2 isolation" do
    test "a network only reads its own rows, even if the SQL forgets the filter" do
      seed()

      assert [[1]] =
               Sql.rows(
                 "SELECT count(*) FROM knowledge.ai_usage_log WHERE network_id IS NOT NULL AND $1::text IS NOT NULL",
                 ["acme"]
               )
    end

    test "a query on the table without a network is refused" do
      assert_raise Tejente.Knowledge.Shared.Infrastructure.TenantGuard.MissingNetworkError, fn ->
        Sql.rows("SELECT count(*) FROM knowledge.ai_usage_log WHERE at > $2", [
          "acme",
          ~U[2026-12-01 00:00:00Z]
        ])
      end
    end

    test "the network report never returns another network's rows" do
      seed()
      report = EctoAiUsageLog.report_network(Scope.new("acme"), filters())

      assert report.totals.calls == 1
      assert Decimal.equal?(report.totals.cost, Decimal.new("0.0012"))
      assert Enum.map(report.recent, & &1.network_id) == ["acme"]
    end
  end

  describe "AI4 report" do
    test "groups by model, operation, day, member and key" do
      :ok = EctoAiUsageLog.record(Scope.new("acme"), entry())

      :ok =
        EctoAiUsageLog.record(
          Scope.new("acme"),
          entry(%{
            operation: "embedding:query",
            kind: "embedding",
            actor_id: "pedro",
            api_key_id: "key_2",
            api_key_name: "mcp-pedro",
            cost: Decimal.new("0.0002")
          })
        )

      report = EctoAiUsageLog.report_network(Scope.new("acme"), filters())

      assert [%{model: "anthropic/claude-haiku-5.5", calls: 2}] = report.models

      assert Enum.sort(Enum.map(report.operations, & &1.operation)) == [
               "embedding:query",
               "extract-claims/3"
             ]

      assert [%{date: ~D[2026-12-10], calls: 2}] = report.days
      assert Enum.map(report.actors, & &1.actor_id) == ["eva", "pedro"]
      assert Enum.any?(report.keys, &(&1.origin == :web))
      assert Enum.any?(report.keys, &(&1.origin == :key and &1.api_key_name == "mcp-pedro"))
    end

    test "the range starts at local midnight in Madrid" do
      window = filters()
      # 1 December 00:00 in Madrid (CET, +1) is 30 November 23:00 UTC.
      assert window.from == ~U[2026-11-30 23:00:00Z]
      assert window.month_to == ~U[2026-12-31 23:00:00Z]
    end

    test "a model filter narrows every aggregate" do
      :ok = EctoAiUsageLog.record(Scope.new("acme"), entry())

      :ok =
        EctoAiUsageLog.record(
          Scope.new("acme"),
          entry(%{model: "another/model", cost: Decimal.new("1.0")})
        )

      report =
        EctoAiUsageLog.report_network(Scope.new("acme"), filters(%{model: "another/model"}))

      assert report.totals.calls == 1
      assert Decimal.equal?(report.totals.cost, Decimal.new("1.0"))
    end
  end

  describe "AI6 budgets" do
    test "validates the limit and the threshold" do
      assert {:ok, budget} =
               AiBudget.new(%{
                 network_id: "acme",
                 monthly_limit: "15,00",
                 alert_at: "0.8",
                 updated_at: DateTime.utc_now(),
                 updated_by: "admin"
               })

      assert budget.monthly_limit == 15.0
      assert budget.alert_at == 0.8

      assert {:error, :invalid_limit} = AiBudget.new(%{monthly_limit: 0, alert_at: 0.8})
      assert {:error, :invalid_alert_at} = AiBudget.new(%{monthly_limit: 10, alert_at: 1.1})
      assert {:ok, _} = AiBudget.new(%{monthly_limit: 10, alert_at: 1.0})
    end

    test "warns at the threshold and is over at the limit" do
      budget = budget(limit: 15.0, alert: 0.8)
      assert AiBudget.status(budget, 11.99) == :ok
      assert AiBudget.status(budget, 12.0) == :warn
      assert AiBudget.status(budget, 15.0) == :over
    end

    test "the instance admin sets and clears it; the network report reads it" do
      seed()

      admin =
        Actor.user("admin-1", ["knowledge.ai_cost.manage", "knowledge.ai_cost.read_network"])

      assert {:ok, _} =
               SetAiBudget.run(%{
                 actor: admin,
                 network: "acme",
                 monthly_limit: 15.0,
                 alert_at: 0.8
               })

      report = EctoAiUsageLog.report(filters())
      assert [%{network_id: "acme", status: :ok, limit: limit}] = report.budgets
      assert Decimal.equal?(limit, Decimal.new("15"))

      network = EctoAiUsageLog.report_network(Scope.new("acme"), filters())
      assert network.budget.status == :ok
      assert Decimal.equal?(network.budget.alert_at, Decimal.new("0.8"))

      assert :ok = ClearAiBudget.run(%{actor: admin, network: "acme"})
      assert EctoAiUsageLog.report_network(Scope.new("acme"), filters()).budget == nil
    end

    test "a user without the manage permission cannot set it" do
      plain = Actor.user("plain", ["knowledge.ai_cost.read_network"])

      assert {:error, {:forbidden, _}} =
               SetAiBudget.run(%{
                 actor: plain,
                 network: "acme",
                 monthly_limit: 15.0,
                 alert_at: 0.8
               })
    end

    test "the budget uses the month to date, not the selected range" do
      seed()
      admin = Actor.user("admin-1", ["knowledge.ai_cost.manage"])

      {:ok, _} =
        SetAiBudget.run(%{actor: admin, network: "acme", monthly_limit: 1.0, alert_at: 0.8})

      today = AiCosts.window(%{range: :today, now: ~U[2026-12-13 12:00:00Z]})
      report = EctoAiUsageLog.report(today)
      budget = Enum.find(report.budgets, &(&1.network_id == "acme"))

      assert report.totals.calls == 0
      assert Decimal.equal?(budget.spent_month, Decimal.new("0.0012"))
    end
  end

  defp budget(limit: limit, alert: alert) do
    %AiBudget{
      network_id: "acme",
      monthly_limit: limit,
      alert_at: alert,
      updated_at: DateTime.utc_now(),
      updated_by: "admin"
    }
  end
end
