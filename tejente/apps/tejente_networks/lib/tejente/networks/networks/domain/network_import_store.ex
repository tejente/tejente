defmodule Tejente.Networks.Networks.Domain.NetworkImportStore do
  @moduledoc "Port for the imports of whole networks (ADR-158). They are the instance's, of no network."
  alias Tejente.Networks.Networks.Domain.NetworkImport

  @callback insert(NetworkImport.t()) :: :ok | {:error, :duplicate}
  @callback get(id :: String.t()) :: NetworkImport.t() | nil
  @callback by_request(request_id :: String.t()) :: NetworkImport.t() | nil
  @doc "As `get/1`, holding the row until the transaction ends."
  @callback lock(id :: String.t()) :: NetworkImport.t() | nil
  @callback update(NetworkImport.t()) :: :ok
  @doc "Newest first."
  @callback list() :: [NetworkImport.t()]

  @doc """
  Takes for `holder` one import with work to do that no server holds at `now`: one queued, running or activated,
  one over whose upload is not removed, or one uploading since before `abandoned`. Its epoch grows.
  """
  @callback claim(holder :: String.t(), now :: DateTime.t(), seconds :: pos_integer()) ::
              NetworkImport.t() | nil
end
