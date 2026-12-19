defmodule Tejente.Networks.Settings.Infrastructure.AreaRetirementAnswerSubscriber do
  @moduledoc "AR4, AR6: the core's answers to a retirement reach `networks` (idempotent, at-least-once)."
  use Tejente.Shared.EventSubscriber

  alias Tejente.KnowledgeContracts.{AreaRetirementConfirmed, AreaRetirementRejected}
  alias Tejente.Networks.Settings.Application.AnswerAreaRetirement

  @impl true
  def name, do: "networks.area_retirement_answer"

  @impl true
  def subscribed_to, do: [AreaRetirementConfirmed, AreaRetirementRejected]

  @impl true
  def handle(%AreaRetirementConfirmed{network_id: network, area_id: area}),
    do: AnswerAreaRetirement.confirmed(network, area)

  def handle(%AreaRetirementRejected{network_id: network, area_id: area, counts: counts}),
    do: AnswerAreaRetirement.rejected(network, area, counts)
end
