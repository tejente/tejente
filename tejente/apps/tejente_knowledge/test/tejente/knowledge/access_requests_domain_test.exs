defmodule Tejente.Knowledge.AccessRequestsDomainTest do
  # SPRINT-033 (ADR-069): states of a request, the grant, its end by the clock and where it reaches. Pure.
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.AccessRequests.Domain.{AccessGrant, AccessRequest}
  alias Tejente.Knowledge.Shared.Domain.{EffectiveLevel, NetworkConfig}

  @now ~U[2026-12-18 10:00:00Z]
  @later ~U[2026-12-18 11:00:00Z]

  defp attrs(extra),
    do:
      Map.merge(
        %{id: "areq_1", area: "comercial", requester: "ana", reason: "To prepare an offer."},
        extra
      )

  defp request(extra \\ %{}) do
    {:ok, request} = AccessRequest.new(attrs(extra), @now)
    request
  end

  defp grant(until) do
    %AccessGrant{
      id: "agrant_1",
      area: "comercial",
      beneficiary: "ana",
      level: :read,
      until: until,
      granted_by: "boss",
      granted_at: @now,
      request: "areq_1"
    }
  end

  test "AR1 a new request is pending, reads by default and keeps who asked and what for" do
    r = request()
    assert r.state == :pending
    assert r.level == :read
    assert [%{action: :requested, by: "ana", reason: "To prepare an offer."}] = r.history
  end

  test "AR1 the reason is required and bounded, the level is read or propose, the end is in the future" do
    for extra <- [
          %{reason: "  "},
          %{reason: String.duplicate("a", 1001)},
          %{level: :write},
          %{until: @now}
        ] do
      assert {:error, %{code: :invalid_input}} = AccessRequest.new(attrs(extra), @now)
    end
  end

  test "AR4 only a pending request is decided or cancelled, and only who asked cancels" do
    r = request()
    assert {:error, %{code: :forbidden}} = AccessRequest.cancel(r, "boss", @later)
    {:ok, approved} = AccessRequest.approve(r, "boss", @later, nil, "agrant_1")
    assert approved.state == :approved
    assert {:error, %{code: :invalid_transition}} = AccessRequest.cancel(approved, "ana", @later)

    assert {:error, %{code: :invalid_transition}} =
             AccessRequest.reject(approved, "boss", @later, "no")

    {:ok, rejected} = AccessRequest.reject(request(), "boss", @later, "not yet")
    assert rejected.state == :rejected

    assert {:error, %{code: :invalid_transition}} =
             AccessRequest.approve(rejected, "boss", @later, nil, "g")

    {:ok, cancelled} = AccessRequest.cancel(request(), "ana", @later)
    assert cancelled.state == :cancelled
  end

  test "AR4 an approval cannot give an end that already passed" do
    assert {:error, %{code: :invalid_input}} =
             AccessRequest.approve(request(), "boss", @later, @now, "agrant_1")
  end

  test "AR5 a grant is current until its end by the clock, with no process" do
    g = grant(@later)
    assert AccessGrant.current?(g, @now)
    refute AccessGrant.current?(g, @later)
    assert AccessGrant.ended?(g, @later)
    assert AccessGrant.current?(grant(nil), ~U[2999-01-01 00:00:00Z])
  end

  test "AR7 the owner revokes a current grant; an ended or revoked one cannot be revoked again" do
    {:ok, revoked} = AccessGrant.revoke(grant(nil), "boss", @later, "project ended")
    assert revoked.state == :revoked
    refute AccessGrant.current?(revoked, @later)

    assert {:error, %{code: :invalid_transition}} =
             AccessGrant.revoke(revoked, "boss", @later, "x")

    assert {:error, %{code: :invalid_transition}} =
             AccessGrant.revoke(grant(@now), "boss", @later, "x")
  end

  describe "AR6 where a grant reaches" do
    setup do
      {:ok, config} =
        NetworkConfig.parse(%{
          "areas" => [
            %{"id" => "comercial", "owner" => "role:boss", "policy" => role_only()},
            %{"id" => "ofertas", "parent" => "comercial", "owner" => "role:boss"},
            %{"id" => "nominas", "parent" => "comercial", "owner" => "role:boss"},
            %{"id" => "detalle", "parent" => "nominas", "owner" => "role:boss"},
            %{
              "id" => "secreta",
              "parent" => "comercial",
              "owner" => "role:boss",
              "policy" => %{"defaultVisibility" => "role:other"}
            },
            %{"id" => "otra", "owner" => "role:boss", "policy" => role_only()}
          ],
          "actors" => [%{"id" => "ana", "kind" => "person", "roles" => []}],
          "matrix" => %{
            # as `networks` sends it: what hangs under a discoverable area is discoverable too
            "visibility" =>
              Map.new(
                ~w(comercial ofertas nominas detalle secreta otra),
                &{&1, "discoverable"}
              ),
            "closed" => ["comercial", "nominas"]
          }
        })

      grant = %{id: "agrant_1", area: "comercial", level: :read, until: @later}
      {:ok, config: %{config | grants: %{"ana" => [grant]}}}
    end

    defp role_only, do: %{"level" => "open", "defaultVisibility" => "internal"}

    defp level(config, area, actor \\ "ana") do
      EffectiveLevel.level(
        config,
        Map.fetch!(config.actors, actor),
        Enum.find(config.areas, &(&1.id == area))
      )
    end

    test "the area and its open sub-areas, never a closed one, what hangs below it or another area",
         %{config: config} do
      assert level(config, "comercial") == :read
      assert level(config, "ofertas") == :read
      assert level(config, "nominas") == nil
      assert level(config, "detalle") == nil
      assert level(config, "secreta") == nil
      assert level(config, "otra") == nil
    end

    test "AR5 after its end the configuration holds it no more", %{config: config} do
      assert config |> NetworkConfig.current(@now) |> level("comercial") == :read
      assert config |> NetworkConfig.current(@later) |> level("comercial") == nil
    end

    test "AR5 the key of an agent only lowers what the grant gives", %{config: config} do
      propose = %{id: "g", area: "comercial", level: :propose, until: nil}
      config = %{config | grants: %{"ana" => [propose]}, key_ceilings: %{"ana" => :read}}
      assert level(config, "comercial") == :read
    end
  end
end
