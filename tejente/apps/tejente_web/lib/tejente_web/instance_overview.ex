defmodule TejenteWeb.InstanceOverview do
  @moduledoc """
  What the menu of the instance says at a glance (WB21, WB22): the counts of its state strip and the notices
  of its tiles. One aggregate read per source, only for who may see it (`nil` otherwise), and nothing of the
  content of a network or of its people.
  """
  alias Tejente.EventBus.Admin
  alias Tejente.Knowledge.Shared.Application.AiCosts
  alias Tejente.Networks.Networks.Application.SummarizeNetworks
  alias Tejente.Shared.Authorization
  alias TejenteWeb.Mail

  @type networks :: %{
          in_use: non_neg_integer(),
          suspended: non_neg_integer(),
          without_admin: non_neg_integer()
        }
  @type budget :: %{
          status: :ok | :warn | :over,
          network: String.t() | nil,
          share: float() | nil,
          count: non_neg_integer()
        }
  @type t :: %{
          networks: networks() | nil,
          budget: budget() | nil,
          failed_events: non_neg_integer() | nil,
          mail?: boolean() | nil
        }

  @spec read(Tejente.Shared.Actor.t()) :: t()
  def read(actor) do
    can? = &Authorization.allowed?(actor, &1)
    listed = listed(actor)

    %{
      networks: listed && networks(listed),
      budget: if(can?.("knowledge.ai_cost.read"), do: budget(actor, listed || [])),
      failed_events: if(can?.("ops.outbox.manage"), do: failed_events()),
      mail?: if(can?.("ops.mail.read"), do: Mail.enabled?())
    }
  end

  # `nil` for who may not list networks
  defp listed(actor) do
    case SummarizeNetworks.run(%{actor: actor}) do
      {:ok, networks} -> networks
      {:error, {:forbidden, _}} -> nil
    end
  end

  defp networks(listed) do
    in_use = Enum.filter(listed, &(&1.status == :active))

    %{
      in_use: length(in_use),
      suspended: Enum.count(listed, &(&1.status == :suspended)),
      without_admin: Enum.count(in_use, &(not &1.has_admin))
    }
  end

  # The status is the one of the AI costs page. Over wins over warning; the one shown has the highest share
  # and `count` are those in its state. A network without a name here is shown by its id.
  defp budget(actor, listed) do
    {:ok, report} = AiCosts.report(actor, %{})
    deleted = for %{status: :deleted, id: id} <- listed, into: MapSet.new(), do: id
    budgets = Enum.reject(report.budgets, &MapSet.member?(deleted, &1.network_id))

    case Enum.find([:over, :warn], fn status -> Enum.any?(budgets, &(&1.status == status)) end) do
      nil ->
        %{status: :ok, network: nil, share: nil, count: 0}

      status ->
        same = Enum.filter(budgets, &(&1.status == status))
        top = Enum.max_by(same, & &1.share)
        name = Enum.find_value(listed, top.network_id, &(&1.id == top.network_id && &1.name))
        %{status: status, network: name, share: top.share, count: length(same)}
    end
  end

  defp failed_events do
    for outbox <- Admin.outboxes(), %{dead: dead} <- Admin.stats(outbox), reduce: 0 do
      total -> total + dead
    end
  end
end
