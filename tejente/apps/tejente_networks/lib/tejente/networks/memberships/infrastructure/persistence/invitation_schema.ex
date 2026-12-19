defmodule Tejente.Networks.Memberships.Infrastructure.Persistence.InvitationSchema do
  @moduledoc false
  use Ecto.Schema

  alias Tejente.Networks.Memberships.Domain.Invitation

  @schema_prefix "networks"
  @primary_key {:id, :string, autogenerate: false}
  schema "invitations" do
    field :network_id, :string
    field :email, :string
    field :actor_id, :string
    field :kind, :string
    field :roles, {:array, :string}, default: []
    field :admin, :boolean, default: false
    field :token_hash, :string
    field :created_by, :string
    field :expires_at, :utc_datetime_usec
    field :status, :string, default: "pending"
    field :accepted_by, :string
    timestamps(type: :utc_datetime_usec)
  end

  def to_row(%Invitation{} = i) do
    i
    |> Map.from_struct()
    |> Map.update!(:kind, &Atom.to_string/1)
    |> Map.update!(:status, &Atom.to_string/1)
  end

  def to_domain(%__MODULE__{} = r) do
    %Invitation{
      id: r.id,
      network_id: r.network_id,
      email: r.email,
      actor_id: r.actor_id,
      kind: String.to_existing_atom(r.kind),
      roles: r.roles,
      admin: r.admin,
      token_hash: r.token_hash,
      created_by: r.created_by,
      expires_at: r.expires_at,
      status: String.to_existing_atom(r.status),
      accepted_by: r.accepted_by
    }
  end
end
