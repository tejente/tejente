defmodule Tejente.Networks.Roles.Domain.Role do
  @moduledoc """
  A role of a network's catalog (RO1): the id `role:<slug>` (the slug comes from the name at creation and never
  changes), a name and a description, plus its card (RP1): `state`, the birth `template` it comes from and
  `archived_at`. `area_scope` and `area_level` are what the template grants (see `Templates`). Pure:
  `create/4`, `update/2`, `archive/2` and `delete/1` return the role with its events.
  """
  alias Tejente.Networks.Roles.Domain.Templates
  alias Tejente.NetworksContracts.{RoleArchived, RoleCreated, RoleDeleted, RoleUpdated}

  @enforce_keys [:network_id, :id, :name]
  defstruct [
    :network_id,
    :id,
    :name,
    :description,
    :template,
    :archived_at,
    :area_scope,
    :area_level,
    state: :active
  ]

  @type t :: %__MODULE__{
          network_id: String.t(),
          id: String.t(),
          name: String.t(),
          description: String.t() | nil,
          template: String.t() | nil,
          archived_at: DateTime.t() | nil,
          area_scope: :all | :internal | nil,
          area_level: String.t() | nil,
          state: :active | :archived
        }

  @id ~r/^role:[a-z0-9][a-z0-9-]*$/
  @max_name 60
  @max_description 500
  @max_slug 40

  @spec valid_id?(term()) :: boolean()
  def valid_id?(id), do: is_binary(id) and Regex.match?(@id, id)

  @doc "A readable name for a role known only by its id (`role:site-manager` → `Site manager`)."
  @spec name_from_id(String.t()) :: String.t()
  def name_from_id(id) do
    text = id |> slug() |> String.replace("-", " ")
    String.upcase(String.first(text)) <> String.slice(text, 1..-1//1)
  end

  @doc "The slug of a role id (`role:site-manager` → `site-manager`)."
  @spec slug(String.t()) :: String.t()
  def slug("role:" <> slug), do: slug

  @doc """
  The id a name gives: lowercase, accents dropped, anything else a single `-`. `{:error, {:invalid, Role, :name}}`
  when nothing is left (a name of symbols only).
  """
  @spec id_for(term()) :: {:ok, String.t()} | {:error, {:invalid, module(), :name}}
  def id_for(name) when is_binary(name) do
    slug =
      name
      |> String.normalize(:nfd)
      |> String.replace(~r/\p{Mn}/u, "")
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9]+/, "-")
      |> String.trim("-")
      |> String.slice(0, @max_slug)
      |> String.trim("-")

    if slug == "", do: invalid(:name), else: {:ok, "role:" <> slug}
  end

  def id_for(_name), do: invalid(:name)

  @doc """
  A new role. `opts`: `template:` (a birth template or nil) and `matrix?:` whether the caller gives its own
  matrix, which then replaces what a template for internal areas would grant; the rule of the `admin`
  template (every area, also the future ones) always holds.
  """
  @spec create(String.t(), term(), term(), keyword()) ::
          {:ok, {t(), [struct()]}} | {:error, term()}
  def create(network_id, name, description, opts \\ []) do
    with {:ok, name} <- name(name),
         {:ok, description} <- description(description),
         {:ok, id} <- id_for(name),
         {:ok, template} <- template(opts[:template]) do
      role = %__MODULE__{network_id: network_id, id: id, name: name, description: description}

      {:ok,
       {granting(role, template, opts[:matrix?] == true),
        [%RoleCreated{network_id: network_id, role_id: id}]}}
    end
  end

  @doc "The role a network is born with for `template` (RP4)."
  @spec from_template(String.t(), Templates.t()) :: t()
  def from_template(network_id, template) do
    role = %__MODULE__{
      network_id: network_id,
      id: template.id,
      name: template.name,
      description: template.description
    }

    granting(role, template, false)
  end

  defp template(nil), do: {:ok, nil}

  defp template(name) do
    case Templates.get(name) do
      nil -> invalid(:template)
      template -> {:ok, template}
    end
  end

  defp granting(role, nil, _own?), do: role

  defp granting(role, %{scope: :internal} = t, true), do: %{role | template: t.template}

  defp granting(role, t, _own?),
    do: %{role | template: t.template, area_scope: t.scope, area_level: t.level}

  @doc "Changes the name and/or the description (the keys of `changes` it sends); the id stays."
  @spec update(t(), map()) :: {:ok, {t(), [struct()]}} | {:error, term()}
  def update(%__MODULE__{state: :archived, id: id}, _changes),
    do: {:error, {:role_archived, [id]}}

  def update(%__MODULE__{} = role, changes) do
    with {:ok, name} <- pick(changes, :name, role.name, &name/1),
         {:ok, description} <- pick(changes, :description, role.description, &description/1) do
      next = %{role | name: name, description: description}

      if next == role,
        do: {:ok, {role, []}},
        else: {:ok, {next, [%RoleUpdated{network_id: role.network_id, role_id: role.id}]}}
    end
  end

  @doc "Archives the role: it keeps its data, and can no longer be given. Repeating it changes nothing."
  @spec archive(t(), DateTime.t()) :: {t(), [struct()]}
  def archive(%__MODULE__{state: :archived} = role, _now), do: {role, []}

  def archive(%__MODULE__{} = role, now),
    do:
      {%{role | state: :archived, archived_at: now},
       [%RoleArchived{network_id: role.network_id, role_id: role.id}]}

  @spec delete(t()) :: {t(), [struct()]}
  def delete(%__MODULE__{} = role),
    do: {role, [%RoleDeleted{network_id: role.network_id, role_id: role.id}]}

  defp pick(changes, key, current, fun) do
    if Map.has_key?(changes, key), do: fun.(Map.get(changes, key)), else: {:ok, current}
  end

  defp name(value) when is_binary(value) do
    name = String.trim(value)

    if name != "" and String.length(name) <= @max_name, do: {:ok, name}, else: invalid(:name)
  end

  defp name(_value), do: invalid(:name)

  defp description(nil), do: {:ok, nil}

  defp description(value) when is_binary(value) do
    case String.trim(value) do
      "" ->
        {:ok, nil}

      text ->
        if String.length(text) <= @max_description, do: {:ok, text}, else: invalid(:description)
    end
  end

  defp description(_value), do: invalid(:description)

  defp invalid(field), do: {:error, {:invalid, __MODULE__, field}}
end
