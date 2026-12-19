defmodule Tejente.Knowledge.DropLinkTest do
  @moduledoc """
  Whoever decides on the area of a proposal can drop a link an ingest suggested before approving
  (IN16). The link lives in the import job, so nothing but the job changes.
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Ingest.Application.{DropLink, Ingest, RunImports}
  alias Tejente.Knowledge.Search.Application.Explore
  alias Tejente.Knowledge.Test.InMemory.{OMap, ScriptedLlm}

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @anchors "The wool is fixed with stainless steel anchors."
  @text "# Facades\n#{@wool} #{@anchors}"

  defp imported do
    w = setup()

    ScriptedLlm.respond(w.env, fn req ->
      if String.starts_with?(req.system, "You find the links") do
        [_, wool_id] = Regex.run(~r/^(\S+): #{Regex.escape(@wool)}/m, req.prompt)
        [_, anchors_id] = Regex.run(~r/^(\S+): #{Regex.escape(@anchors)}/m, req.prompt)

        %{
          "links" => [
            %{
              "from" => anchors_id,
              "to" => wool_id,
              "type" => "uses",
              "confidence" => 0.9,
              "reason" => "The text says so."
            }
          ]
        }
      else
        %{"claims" => for(t <- [@wool, @anchors], do: %{"text" => t, "excerpt" => t})}
      end
    end)

    {:ok, r} =
      Ingest.run(w.d, "ana", %{
        request_id: req(),
        area: "building-solutions",
        source: %{
          location: "drive://facades.txt",
          file: %{content: @text, name: "facades.txt", media_type: "text/plain"}
        }
      })

    {:ok, _} = RunImports.run(w.d)

    ids =
      for t <- [@wool, @anchors],
          do:
            Enum.find(OMap.values(db(w).claims), &(&1.text == t and &1.import.job == r.job_id)).id

    [wool, anchors] = ids
    %{w: w, job: r.job_id, wool: wool, anchors: anchors}
  end

  defp drop(w, actor, id, to), do: DropLink.run(w.d, actor, %{request_id: req(), id: id, to: to})

  defp links(w, id) do
    {:ok, %{review: %{proposals: ps}}} = Explore.run(w.d, "ana", %{mode: :to_review})
    Enum.find(ps, &(&1.id == id)).links
  end

  describe "drop a suggested link (IN16)" do
    test "IN16 the decider drops one link; the proposal and its approval go on without it" do
      %{w: w, job: job, wool: wool, anchors: anchors} = imported()
      assert [%{to: ^wool}] = links(w, anchors)

      assert {:ok, %{dropped: 1}} = drop(w, "ana", anchors, wool)

      assert links(w, anchors) == []
      assert OMap.get(db(w).imports, job).counts.links_removed == 1

      {:ok, %{results: results}} =
        Decide.run(w.d, "ana", %{request_id: req(), ids: [wool, anchors], action: :approve})

      assert Enum.all?(results, & &1.ok)
      assert db(w).edges == []
    end

    test "IN16 someone who does not decide on the area cannot drop it" do
      %{w: w, wool: wool, anchors: anchors} = imported()

      assert {:error, %{code: :forbidden}} = drop(w, "marta", anchors, wool)
      assert [%{to: ^wool}] = links(w, anchors)
    end

    test "IN16 a link that does not exist is not found, and it is not asked twice" do
      %{w: w, wool: wool, anchors: anchors} = imported()

      assert {:error, %{code: :not_found}} = drop(w, "ana", wool, anchors)
      assert {:ok, _} = drop(w, "ana", anchors, wool)
      assert {:error, %{code: :not_found}} = drop(w, "ana", anchors, wool)
    end

    test "IN16 an approved claim has no links to drop" do
      %{w: w, wool: wool, anchors: anchors} = imported()
      {:ok, _} = Decide.run(w.d, "ana", %{request_id: req(), ids: [anchors], action: :approve})

      assert {:error, %{code: :invalid_state}} = drop(w, "ana", anchors, wool)
    end
  end
end
