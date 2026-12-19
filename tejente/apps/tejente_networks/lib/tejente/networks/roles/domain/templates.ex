defmodule Tejente.Networks.Roles.Domain.Templates do
  @moduledoc """
  The birth templates of a role (RP4), as data: what a role made from one is called and what it grants before
  anybody sets a cell. `scope` is `:all` (every area, also the ones created later), `:internal` (the areas
  whose audience is `internal` and that nobody has restricted) or `nil` (nothing until it is granted).
  """

  @templates [
    %{
      template: "admin",
      id: "role:admin",
      name: "Admin",
      description: "Owner of every area, the ones created later too.",
      scope: :all,
      level: "owner"
    },
    %{
      template: "member",
      id: "role:member",
      name: "Member",
      description: "Writes in the internal areas.",
      scope: :internal,
      level: "write"
    },
    %{
      template: "reader",
      id: "role:reader",
      name: "Reader",
      description: "Reads the internal areas.",
      scope: :internal,
      level: "read"
    },
    %{
      template: "external_collaborator",
      id: "role:external-collaborator",
      name: "External collaborator",
      description: "Has nothing until it is granted.",
      scope: nil,
      level: nil
    }
  ]

  @type t :: %{
          template: String.t(),
          id: String.t(),
          name: String.t(),
          description: String.t(),
          scope: :all | :internal | nil,
          level: String.t() | nil
        }

  @spec all() :: [t()]
  def all, do: @templates

  @spec names() :: [String.t()]
  def names, do: Enum.map(@templates, & &1.template)

  @spec get(term()) :: t() | nil
  def get(template), do: Enum.find(@templates, &(&1.template == template))
end
