defmodule Tejente.Knowledge.Test.Generators do
  @moduledoc "StreamData generators and random primitives shared by the mothers of Knowledge."
  import StreamData

  def uuid, do: map(binary(length: 16), &format_uuid/1)
  def text(min \\ 1, max \\ 255), do: string(:alphanumeric, min_length: min, max_length: max)

  def random_uuid, do: Enum.at(uuid(), 0)
  def random_text(min \\ 1, max \\ 40), do: Enum.at(text(min, max), 0)

  defp format_uuid(<<a::32, b::16, _::4, c::12, _::2, d::14, e::48>>) do
    <<a::32, b::16, 4::4, c::12, 2::2, d::14, e::48>>
    |> Base.encode16(case: :lower)
    |> then(fn <<a::binary-8, b::binary-4, c::binary-4, d::binary-4, e::binary-12>> ->
      "#{a}-#{b}-#{c}-#{d}-#{e}"
    end)
  end
end

defmodule Tejente.Knowledge.Test.FailingRepository do
  @moduledoc "Repository whose writes fail, to prove nothing is published."
  def save(_), do: {:error, :boom}
  def search(_ \\ nil), do: nil
end
