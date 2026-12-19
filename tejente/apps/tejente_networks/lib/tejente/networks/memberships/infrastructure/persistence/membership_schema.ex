defmodule Tejente.Networks.Memberships.Infrastructure.Persistence.MembershipSchema do
  @moduledoc false
  use Ecto.Schema
  import Ecto.Changeset

  alias Tejente.Networks.Memberships.Domain.Membership

  @schema_prefix "networks"
  @primary_key false
  schema "memberships" do
    field :network_id, :string, primary_key: true
    field :user_id, :string, primary_key: true
    field :actor_id, :string
    field :name, :string
    field :kind, :string
    field :roles, {:array, :string}, default: []
    field :admin, :boolean, default: false
    field :wake_on_handoff, :boolean, default: false
    field :role_until, :map
    field :role_reason, :map
    field :joined_at, :utc_datetime_usec, autogenerate: {DateTime, :utc_now, []}
  end

  def changeset(%Membership{} = m) do
    %__MODULE__{}
    |> change(columns(m))
    |> unique_constraint(:actor_id, name: :memberships_network_id_actor_id_index)
    |> unique_constraint(:user_id, name: :memberships_pkey)
    |> unique_constraint(:name, name: :memberships_network_id_name_index)
  end

  @doc "The stored columns of a membership, with the dates of the role ends as ISO 8601 strings."
  def columns(%Membership{} = m) do
    m
    |> Map.from_struct()
    |> Map.delete(:joined_at)
    |> Map.update!(:kind, &Atom.to_string/1)
    |> Map.update!(:role_until, &encode_until/1)
    |> Map.update!(:role_reason, &(&1 || %{}))
  end

  defp encode_until(map) when is_map(map),
    do: Map.new(map, fn {role, at} -> {role, DateTime.to_iso8601(at)} end)

  defp encode_until(_other), do: %{}

  def to_domain(%__MODULE__{} = row) do
    %Membership{
      user_id: row.user_id,
      network_id: row.network_id,
      actor_id: row.actor_id,
      name: row.name,
      kind: kind(row.kind),
      roles: row.roles,
      admin: row.admin == true,
      wake_on_handoff: row.wake_on_handoff == true,
      role_until: decode_until(row.role_until),
      role_reason: row.role_reason || %{},
      joined_at: row.joined_at
    }
  end

  defp decode_until(nil), do: %{}

  defp decode_until(map) when is_map(map) do
    for {role, value} <- map,
        {:ok, at} <- [decode_date(value)],
        into: %{},
        do: {role, at}
  end

  defp decode_date(%DateTime{} = at), do: {:ok, at}

  defp decode_date(iso) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, at, _offset} -> {:ok, at}
      _ -> :error
    end
  end

  defp decode_date(_other), do: :error

  # Literal atoms: `String.to_existing_atom/1` fails at boot in dev, where modules load lazily.
  defp kind("person"), do: :person
  defp kind("agent"), do: :agent
end
