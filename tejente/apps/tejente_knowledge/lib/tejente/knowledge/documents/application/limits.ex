defmodule Tejente.Knowledge.Documents.Application.Limits do
  @moduledoc false
  # What an area keeps (CU10): any type, and as many bytes as its policy says or the installation's
  # default, never above the installation's maximum (ADR-091).
  alias Tejente.Knowledge.Shared.Application.Context

  def max_bytes(config, area) do
    min(area.policy.custody[:max_bytes] || config.custody_default_bytes, config.custody_max_bytes)
  end

  def check!(config, area, name, media_type, size) do
    max = max_bytes(config, area)

    if size > max,
      do:
        Context.fail!(
          :file_too_large,
          "Area #{area.id} keeps files of at most #{max} bytes, by any route. Up to that size, a " <>
            "file that is not small text goes by upload link: call custody deposit with name, size " <>
            "and sha256 (no text or file), then PUT the bytes to the uploadUrl it answers"
        )

    ext = name |> Path.extname() |> String.trim_leading(".") |> String.downcase()
    types = area.policy.custody[:file_types]

    if types not in [nil, []] and ext not in types and media_type not in types,
      do: Context.fail!(:file_type_not_kept, "Area #{area.id} does not keep #{name}")

    :ok
  end
end
