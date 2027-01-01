defmodule Tejente.Networks.Networks.Application.RequestImport do
  @moduledoc """
  NI1: the instance account asks to import a whole network: `size` bytes, sent in parts. `request_id` makes
  asking again the same import (NI8). Never an API key nor an administrator of a network.

  `input`: `actor`, `request_id`, `size`, `max_size`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Networks.Application.Imports
  alias Tejente.Networks.Networks.Domain.NetworkImport
  alias Tejente.Shared.Actor

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Imports.authorize(input[:actor]),
         :ok <- request(input[:request_id]),
         :ok <- size(input[:size], input[:max_size]) do
      case deps.imports.by_request(input.request_id) do
        nil -> create(input, deps)
        job -> same(job, input)
      end
    end
  end

  defp create(input, deps) do
    job = %NetworkImport{
      id: "import_" <> Base.encode16(:crypto.strong_rand_bytes(12), case: :lower),
      request_id: input.request_id,
      requested_by: Actor.principal_id(input.actor),
      state: :uploading,
      size: input.size,
      inserted_at: deps.clock.utc_now()
    }

    case deps.imports.insert(job) do
      :ok -> {:ok, job}
      # the same request twice at once
      {:error, :duplicate} -> same(deps.imports.by_request(input.request_id), input)
    end
  end

  defp same(%{size: size} = job, %{size: size}), do: {:ok, job}
  defp same(_job, _input), do: {:error, {:already_exists, NetworkImport, :request_id}}

  defp request(id),
    do:
      if(NetworkImport.request_id?(id),
        do: :ok,
        else: {:error, {:invalid, NetworkImport, :request_id}}
      )

  defp size(size, max) when is_integer(size) and size > 0 do
    if size <= max, do: :ok, else: {:error, {:too_large, max}}
  end

  defp size(_size, _max), do: {:error, {:invalid, NetworkImport, :size}}

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
