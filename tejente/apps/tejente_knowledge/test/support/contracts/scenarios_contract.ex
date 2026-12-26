defmodule Tejente.Knowledge.Test.Contracts.ScenariosContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      alias Tejente.Knowledge.Test.Contracts.ScenarioFlows, as: Flows

      describe "scenarios" do
        test "ST2 publishes, links, searches, changes, cascades and traces" do
          Flows.publishes_links_searches(scenario_stores())
        end

        test "ST2 answers a repeated request with the stored result" do
          Flows.answers_a_repeated_request(scenario_stores())
        end

        test "ST2 merges duplicates and moves their links" do
          Flows.merges_duplicates(scenario_stores())
        end

        test "ST2 disputes a claim, escalates and resolves it" do
          Flows.disputes_escalates_resolves(scenario_stores())
        end

        test "ST2 turns a reported question into a resolved gap" do
          Flows.reported_question_to_resolved_gap(scenario_stores())
        end

        test "ST2 notifies a subscribed query" do
          Flows.notifies_a_subscribed_query(scenario_stores())
        end

        test "ST2 imports pre-extracted claims for review" do
          Flows.imports_pre_extracted(scenario_stores())
        end

        test "ST2 warns, expires, and purges old subscriptions" do
          Flows.warns_expires_purges(scenario_stores())
        end

        test "ST2 explores: generated questions are cached and failed searches become predicted gaps" do
          Flows.explores(scenario_stores())
        end
      end
    end
  end
end
