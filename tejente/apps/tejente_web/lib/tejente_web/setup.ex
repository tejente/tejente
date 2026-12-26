defmodule TejenteWeb.Setup do
  @moduledoc """
  ON3, ON10: where the onboarding of the instance stands, who goes through it and where an account lands.
  `state/1` is the only source: the gate, the landing, the LiveView and the controller of the onboarding all
  ask it, and nothing is stored for it (`GetSetupState`).
  """
  use TejenteWeb, :verified_routes

  alias Tejente.Accounts.Users.Application.FindEmails
  alias Tejente.Networks.Memberships.Application.ListMyNetworks
  alias Tejente.Networks.Networks.Application.GetSetupState
  alias Tejente.Shared.{Actor, Authorization}
  alias TejenteWeb.{Mail, OpenRegistration}

  @create "networks.network.create"
  # the names the log and the permissions give to who is not a member
  @not_names ~w(system instance-admin)

  # letters the decomposition of an accent does not reach
  @folds %{"ß" => "ss", "æ" => "ae", "œ" => "oe", "ø" => "o", "đ" => "d", "ł" => "l"}

  @spec may_create?(Actor.t()) :: boolean()
  def may_create?(actor), do: Authorization.allowed?(actor, @create)

  @doc "The state of the onboarding for `actor`: `:done` for who may not create networks."
  @spec state(Actor.t()) :: :no_network | {:needs_admin, map()} | :done
  def state(actor) do
    if may_create?(actor) do
      # the instance's own question, whatever else the account may read
      {:ok, state} = GetSetupState.run(%{actor: Actor.system()})
      state
    else
      :done
    end
  end

  @doc "Whether `/setup` applies to `actor` now."
  @spec pending?(Actor.t()) :: boolean()
  def pending?(actor), do: state(actor) != :done

  @doc "The first screen of a signed-in account."
  @spec landing(Actor.t()) :: String.t()
  def landing(actor) do
    cond do
      pending?(actor) -> ~p"/setup"
      may_create?(actor) and no_networks?(actor) -> ~p"/admin"
      # OR8: who left the sign-up half way
      OpenRegistration.pending?(actor) -> ~p"/sign-up/network"
      true -> ~p"/networks"
    end
  end

  @doc "The e-mail of the account that is setting up."
  @spec email(Actor.t()) :: String.t() | nil
  def email(actor) do
    id = Actor.principal_id(actor)
    {:ok, emails} = FindEmails.run(%{actor: Actor.system(), user_ids: [id]})
    Map.get(emails, id)
  end

  @doc """
  ON12, ON15: the id a name gives: lowercase, accents dropped, anything else a single `-`, at most 63
  characters. Empty when nothing is left.
  """
  @spec slug(String.t()) :: String.t()
  def slug(name) do
    name
    |> String.downcase()
    |> String.replace(Map.keys(@folds), &Map.fetch!(@folds, &1))
    |> String.normalize(:nfd)
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.replace(~r/[^a-z0-9]+/, "-")
    |> String.trim("-")
    |> String.slice(0, 63)
    |> String.trim("-")
  end

  @doc "AUTH22: whether `id` is kept for who is not a member, so no member is given it."
  @spec reserved_id?(String.t()) :: boolean()
  def reserved_id?(id), do: id in @not_names

  @doc "The public address of the instance, without the scheme."
  @spec host() :: String.t()
  def host do
    base = if Mail.public_url() == "", do: TejenteWeb.Endpoint.url(), else: Mail.public_url()
    String.replace(base, ~r{^https?://}, "")
  end

  @doc "What comes before the id in the address of a network, without the scheme."
  @spec address_prefix() :: String.t()
  def address_prefix, do: host() <> "/n/"

  defp no_networks?(actor),
    do: match?({:ok, []}, ListMyNetworks.run(Actor.principal_id(actor)))
end
