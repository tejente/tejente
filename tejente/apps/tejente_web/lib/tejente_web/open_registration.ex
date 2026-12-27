defmodule TejenteWeb.OpenRegistration do
  @moduledoc """
  Open registration at the web edge (OR1–OR8). It is the adapter of `RegistrationConditions`: strangers are taken in
  only while the instance has mail, to check their address, and published legal texts (LT1: the default ones do not count). And it says who is still
  to create their network: a person with an account and no network, while there is room. It is also the adapter of
  `AiSpend`: `knowledge` counts what the AI credits spent, and `networks` compares it with the monthly cap (OR18).
  """
  @behaviour Tejente.Networks.Networks.Domain.RegistrationConditions
  @behaviour Tejente.Networks.Networks.Domain.AiSpend

  require Logger

  alias Tejente.Knowledge.Shared.Application.AiCosts

  alias Tejente.Networks.Memberships.Application.ListMyNetworks

  alias Tejente.Networks.Networks.Application.{
    CheckRegistration,
    GetAiPayment,
    GetExpiry,
    GetLifetime,
    GetStorageLimit,
    OpenNetwork
  }

  alias Tejente.Shared.Actor
  alias TejenteWeb.{Legal, Mail, PlatformAccounts}

  @impl true
  def missing do
    for {what, false} <- [mail: Mail.enabled?(), legal: Legal.published?()], do: what
  end

  # what cannot be read is said, never guessed: registration with credit closes meanwhile
  @impl true
  def month_spent(month) do
    {:ok, AiCosts.credit_month_spent(month)}
  rescue
    error -> unread(error.__struct__)
  catch
    kind, _ -> unread(kind)
  end

  defp unread(what) do
    Logger.warning("the spend of the AI credits was not read: #{inspect(what)}")
    :unavailable
  end

  @doc "OR16: who pays the AI of a network created now."
  @spec ai_payment() :: :visitor_key | :instance_credit
  def ai_payment do
    {:ok, payment} = GetAiPayment.run(%{})
    payment
  end

  @doc "Whether a stranger may register now."
  @spec state() :: :open | :full | :closed
  def state do
    {:ok, state} = CheckRegistration.run(%{})
    state
  end

  @doc "Whether `actor` may create a network of their own now."
  @spec available?(Actor.t()) :: boolean()
  def available?(actor) do
    OpenNetwork.available(%{actor: actor}) == :ok and
      not PlatformAccounts.platform?(Actor.principal_id(actor))
  end

  @doc "OR10: the most bytes of files `network` may keep, or nil: what `EctoStorageLedger` asks."
  @spec storage_limit(String.t()) :: pos_integer() | nil
  def storage_limit(network) do
    {:ok, limit} = GetStorageLimit.run(%{actor: Actor.system(), network: network})
    limit
  end

  @doc "OR12: the days a network created now lasts, 0 for no end."
  @spec days() :: non_neg_integer()
  def days do
    {:ok, days} = GetLifetime.run(%{})
    days
  end

  @doc "OR13: when `network` is deleted, for its administrators and in its last 7 days; nil otherwise."
  @spec ends_at(%{network: String.t(), admin: boolean()}) :: DateTime.t() | nil
  def ends_at(%{network: network, admin: true}) do
    {:ok, ends_at} = GetExpiry.run(%{network: network})
    ends_at
  end

  def ends_at(_scope), do: nil

  @doc "OR8: whether `actor` left the sign-up half way, so that signing in goes on with it."
  @spec pending?(Actor.t()) :: boolean()
  def pending?(%{kind: :user} = actor),
    do: available?(actor) and match?({:ok, []}, ListMyNetworks.run(Actor.principal_id(actor)))

  def pending?(_actor), do: false
end
