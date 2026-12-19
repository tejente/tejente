defmodule Tejente.Knowledge.LinkPreviewTest do
  # MG9: what `Link` would do, said before sending (plan D6). Read-only.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [setup: 0, tx: 1, link: 3, link: 4, db: 1, req: 0]

  alias Tejente.Knowledge.Graph.Application.{Link, LinkPreview}
  alias Tejente.Knowledge.Shared.Domain.SuspicionCause
  alias Tejente.Knowledge.Test.Contracts.Helpers

  defp world(claims) do
    w = setup()

    for claim <- claims do
      {id, fields} = claim
      :ok = w.d.claims.save(tx(w.d), Helpers.claim(id, fields))
    end

    w
  end

  defp claims(ids, fields \\ []), do: Enum.map(ids, &{&1, fields})

  defp preview(w, actor, from, to, type \\ :depends_on),
    do: LinkPreview.run(w.d, actor, %{from: from, to: to, type: type})

  test "MG9 a link to a clean claim is allowed and nothing is inherited or written" do
    w = world(claims(~w(claim_source claim_target)))
    before = db(w)

    assert {:ok,
            %{allowed: true, cycle: false, exists: false, inherits: [], reaches: 0, hidden: 0}} =
             preview(w, "luis", "claim_source", "claim_target")

    assert db(w) == before
  end

  test "MG9 a link that would close a circle of dependencies is not allowed" do
    w = world(claims(~w(claim_source claim_middle claim_target)))
    link(w, "claim_target", "claim_middle")
    link(w, "claim_middle", "claim_source")

    assert {:ok, %{allowed: false, cycle: true}} =
             preview(w, "luis", "claim_source", "claim_target")

    # only `depends_on` forbids circles, as `Link` does (invariant 8)
    assert {:ok, %{allowed: true, cycle: false}} =
             preview(w, "luis", "claim_source", "claim_target", :uses)
  end

  test "MG9 says what the claim would inherit from the target and how many dependents it reaches" do
    w =
      world(
        claims(~w(claim_source claim_direct claim_indirect)) ++
          [{"claim_stale", [state: :expired]}] ++ claims(~w(claim_applied))
      )

    link(w, "claim_direct", "claim_source")
    link(w, "claim_indirect", "claim_direct", :uses)
    # cascades do not follow `applies`
    link(w, "claim_applied", "claim_source", :applies)

    assert {:ok,
            %{allowed: true, inherits: [%{origin: :expiry, root: "claim_stale"}], reaches: 2}} =
             preview(w, "luis", "claim_source", "claim_stale")

    # and that is what `Link` then does
    assert {:ok, %{inherited: [%{origin: :expiry, root: "claim_stale"}]}} =
             Link.run(w.d, "luis", %{
               request_id: req(),
               from: "claim_source",
               to: "claim_stale",
               type: :depends_on
             })

    marked =
      for c <- ~w(claim_direct claim_indirect claim_applied),
          Tejente.Knowledge.Test.Fixture.claim(w, c).state == :suspect,
          do: c

    assert marked == ["claim_direct", "claim_indirect"]
  end

  test "MG9 an `applies` link carries no doubt" do
    w = world(claims(~w(claim_source)) ++ [{"claim_stale", [state: :expired]}])

    assert {:ok, %{inherits: [], reaches: 0}} =
             preview(w, "luis", "claim_source", "claim_stale", :applies)
  end

  test "MG9 causes the claim already has are not inherited again" do
    cause = SuspicionCause.new("root", :change, "v2")

    w =
      world([
        {"claim_source", [state: :suspect, suspicion_causes: [cause]]},
        {"claim_target", [state: :suspect, suspicion_causes: [cause]]}
      ])

    assert {:ok, %{inherits: [], reaches: 0}} = preview(w, "luis", "claim_source", "claim_target")
  end

  test "MG9 counts the dependents the member cannot see and names no root it cannot see" do
    cause = SuspicionCause.new("claim_secret_root", :change, "v2")
    hidden = [area: "projects", visibility: "role:partner"]

    w =
      world(
        claims(~w(claim_source claim_open)) ++
          [{"claim_doubtful", [state: :suspect, suspicion_causes: [cause]]}] ++
          claims(~w(claim_secret claim_secret_root), hidden)
      )

    link(w, "claim_open", "claim_source")
    link(w, "claim_secret", "claim_source")

    assert {:ok, preview} = preview(w, "pedro", "claim_source", "claim_doubtful")
    assert %{reaches: 1, hidden: 1, inherits: [%{origin: :change, root: nil}]} = preview
    refute inspect(preview) =~ "claim_secret"

    assert {:ok, %{reaches: 2, hidden: 0, inherits: [%{root: "claim_secret_root"}]}} =
             preview(w, "marta", "claim_source", "claim_doubtful")
  end

  test "MG9 says that the link already exists" do
    w = world(claims(~w(claim_source claim_target)))
    link(w, "claim_source", "claim_target")

    assert {:ok, %{allowed: true, exists: true}} =
             preview(w, "luis", "claim_source", "claim_target")
  end

  test "MG9 refuses what `Link` refuses, with the same error" do
    w =
      world(
        claims(~w(claim_source claim_target)) ++
          [{"claim_gone", [state: :archived]}, {"claim_draft", [state: :proposed]}] ++
          [{"claim_secret", [area: "projects", visibility: "role:partner"]}]
      )

    for {from, to, type, code} <- [
          {"claim_source", "claim_source", :depends_on, :invalid_link},
          {"claim_source", "claim_gone", :depends_on, :invalid_target},
          {"claim_source", "claim_draft", :depends_on, :invalid_target},
          {"claim_source", "claim_secret", :depends_on, :not_found},
          {"claim_source", "claim_nope", :depends_on, :not_found},
          {"claim_gone", "claim_target", :depends_on, :invalid_source},
          {"claim_source", "claim_target", :translates, :invalid_type}
        ] do
      assert {:error, %{code: ^code}} = preview(w, "pedro", from, to, type),
             "#{from} → #{to} (#{type})"

      assert {:error, %{code: ^code}} =
               Link.run(w.d, "pedro", %{request_id: req(), from: from, to: to, type: type})
    end
  end
end
