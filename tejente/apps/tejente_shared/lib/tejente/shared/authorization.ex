defmodule Tejente.Shared.Authorization do
  @moduledoc """
  The one global permission check. Every command use case starts with

      with :ok <- Tejente.Shared.Authorization.authorize(input[:actor], @permission) do

  A missing actor is forbidden (secure by default). Ownership rules ("only the
  author may…") are not permissions: they live in the aggregate.
  """
  alias Tejente.Shared.Actor

  @type error :: {:forbidden, String.t()}

  @spec authorize(Actor.t() | nil, String.t()) :: :ok | {:error, error()}
  def authorize(actor, permission) do
    if allowed?(actor, permission), do: :ok, else: {:error, {:forbidden, permission}}
  end

  @doc "For the UI (hide what cannot be done). The use case still authorizes."
  @spec allowed?(Actor.t() | nil, String.t()) :: boolean()
  def allowed?(%Actor{kind: :system}, _permission), do: true
  def allowed?(%Actor{kind: :anonymous}, _permission), do: false
  def allowed?(%Actor{permissions: :all}, _permission), do: true
  def allowed?(%Actor{permissions: %MapSet{} = set}, permission), do: permission in set
  def allowed?(_actor, _permission), do: false
end
