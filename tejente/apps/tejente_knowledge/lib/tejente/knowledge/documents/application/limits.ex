defmodule Tejente.Knowledge.Documents.Application.Limits do
  @moduledoc false
  # What an area keeps (CU10): 10 MB of any type unless its policy says otherwise.
  alias Tejente.Knowledge.Shared.Application.Context

  @default_max 10 * 1024 * 1024

  def max_bytes(area), do: area.policy.custody[:max_bytes] || @default_max

  def check!(area, name, media_type, size) do
    if size > max_bytes(area),
      do:
        Context.fail!(
          :file_too_large,
          "Area #{area.id} keeps files of at most #{max_bytes(area)} bytes"
        )

    ext = name |> Path.extname() |> String.trim_leading(".") |> String.downcase()
    types = area.policy.custody[:file_types]

    if types not in [nil, []] and ext not in types and media_type not in types,
      do: Context.fail!(:file_type_not_kept, "Area #{area.id} does not keep #{name}")

    :ok
  end
end
