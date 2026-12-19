defmodule Tejente.Networks.Settings.Domain.AreaConfigValidator do
  @moduledoc """
  Port: does this area list make a valid configuration (levels, durations, forbidden-data rules, visibility,
  policy inheritance)? The adapter is the core's own parser, so what `networks` saves is always what the core
  can load: the two can never disagree.
  """
  @callback validate(areas :: [map()]) :: :ok | {:error, [String.t()]}
end
