defmodule TejenteWeb.Test.RaisingEmbedder do
  @moduledoc "An embedder that fails with an internal detail that must never reach a client."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.Embedder

  @impl true
  def model(_scope), do: "hashing-64"

  @impl true
  def embed(_scope, _texts, _input), do: raise("connection to 10.0.0.5 refused")
end

defmodule TejenteWeb.Test.OtherEmbedder do
  @moduledoc "An embedder of another model than the vectors of the index."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.Embedder

  @impl true
  def model(_scope), do: "test/other"

  @impl true
  def embed(_scope, texts, _input), do: {:ok, Enum.map(texts, fn _ -> [1.0] end)}
end
