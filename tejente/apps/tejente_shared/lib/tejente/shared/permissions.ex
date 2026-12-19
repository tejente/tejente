defmodule Tejente.Shared.Permissions do
  @moduledoc """
  Each module of a context declares the permissions its use cases check:

      defmodule Catalog.Products.Application.Permissions do
        use Tejente.Shared.Permissions, ~w(catalog.product.create catalog.product.rename)
      end

  and a use case takes its permission at compile time, so a typo does not compile:

      @permission Permissions.fetch!("catalog.product.create")

  Every such module is listed in config (atoms: no compile-time dependency); the
  identity context maps roles to these strings and validates its role map
  against `configured/0`:

      config :tejente_shared, Tejente.Shared.Permissions, sources: [Catalog.Products.Application.Permissions, ...]

  **Internal** permissions guard commands only the system actor runs (subscribers):
  no role may grant them and no API key may delegate them.

      use Tejente.Shared.Permissions, internal: ~w(catalog.product_counter.increment)
      use Tejente.Shared.Permissions, public: ~w(catalog.product.create), internal: ~w(catalog.product.reindex)
  """
  @callback permissions() :: [String.t()]
  @callback internal_permissions() :: [String.t()]

  @format ~r/^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*){2}$/

  @doc "`<ctx>.<aggregate>.<verb>`, lowercase."
  @spec valid?(term()) :: boolean()
  def valid?(permission), do: is_binary(permission) and permission =~ @format

  @doc "Union of the permissions declared by `modules`."
  @spec all([module()]) :: [String.t()]
  def all(modules), do: modules |> Enum.flat_map(& &1.permissions()) |> Enum.uniq() |> Enum.sort()

  @doc "Union of the internal permissions declared by `modules`."
  @spec internal([module()]) :: [String.t()]
  def internal(modules),
    do: modules |> Enum.flat_map(& &1.internal_permissions()) |> Enum.uniq() |> Enum.sort()

  @doc "Every permission declared by the configured sources."
  @spec configured() :: [String.t()]
  def configured, do: all(sources())

  @doc "Internal permissions declared by the configured sources."
  @spec configured_internal() :: [String.t()]
  def configured_internal, do: internal(sources())

  @doc "Permissions a role may grant and an API key may delegate."
  @spec configured_delegable() :: [String.t()]
  def configured_delegable, do: configured() -- configured_internal()

  @doc "Configured sources that are not compiled in (a typo, or an app missing from deps)."
  @spec missing_sources() :: [module()]
  def missing_sources,
    do:
      :tejente_shared
      |> Application.get_env(__MODULE__, [])
      |> Keyword.get(:sources, [])
      |> Enum.reject(&Code.ensure_loaded?/1)

  # Only loaded modules: an app tested alone does not compile the other contexts.
  # The composition root checks `missing_sources/0` at boot.
  defp sources do
    :tejente_shared
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:sources, [])
    |> Enum.filter(&Code.ensure_loaded?/1)
  end

  defmacro __using__(declared) do
    {public, internal} =
      if is_list(declared) and declared != [] and Keyword.keyword?(declared),
        do: {Keyword.get(declared, :public, []), Keyword.get(declared, :internal, [])},
        else: {declared, []}

    quote bind_quoted: [public: public, internal: internal] do
      @behaviour Tejente.Shared.Permissions

      for p <- public ++ internal, not Tejente.Shared.Permissions.valid?(p) do
        raise ArgumentError, "invalid permission #{inspect(p)}: use <ctx>.<aggregate>.<verb>"
      end

      @permissions public ++ internal
      @internal_permissions internal

      @impl true
      def permissions, do: @permissions

      @impl true
      def internal_permissions, do: @internal_permissions

      @doc "Returns `permission` if declared here, raises otherwise (use it in `@permission`)."
      def fetch!(permission) do
        if permission in @permissions,
          do: permission,
          else: raise(ArgumentError, "#{permission} is not declared in #{inspect(__MODULE__)}")
      end
    end
  end
end
