defmodule Tejente.Knowledge.Shared.Infrastructure.S3.Config do
  @moduledoc """
  Where the S3 server is and how to sign for it (AD7). The credentials are left out when it is inspected,
  so an error report or a log never carries them.
  """

  # S3 refuses a part of a multipart upload under 5 MiB, the last one apart
  @part_bytes 8 * 1024 * 1024

  @derive {Inspect, except: [:access_key, :secret_key]}
  @enforce_keys [:endpoint, :bucket, :region, :access_key, :secret_key]
  defstruct [
    :endpoint,
    :bucket,
    :region,
    :access_key,
    :secret_key,
    prefix: "",
    path_style: true,
    part_bytes: @part_bytes,
    retry_delay: 200,
    # the HTTP client, `:httpc.request/4` unless a test needs one that fails
    request: &:httpc.request/4
  ]

  @type t :: %__MODULE__{
          endpoint: String.t(),
          bucket: String.t(),
          region: String.t(),
          access_key: String.t(),
          secret_key: String.t(),
          prefix: String.t(),
          path_style: boolean(),
          part_bytes: pos_integer(),
          retry_delay: non_neg_integer(),
          request: (atom(), tuple(), keyword(), keyword() -> term())
        }
end
