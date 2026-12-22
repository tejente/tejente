defmodule Tejente.Knowledge.Shared.Domain.Ports.DocumentReader do
  @moduledoc """
  Turns a file into text sections (ADR-015/026/099).
  """

  @type reason ::
          {:unsupported_media_type, String.t()}
          | :not_text
          | :not_a_pdf
          | :damaged
          | :password
          | :no_text
          | :too_much_text
          | :unreadable
          | :busy
          | :reader_unavailable

  @type section :: %{
          optional(:title) => String.t(),
          optional(:page) => pos_integer(),
          text: String.t()
        }

  @doc "The media types it reads, each with the extension of its files."
  @callback types() :: [{media_type :: String.t(), extension :: String.t()}]

  @doc """
  Whether the file can be read, told before it is kept or queued. A reader of files with pages says how
  many there are. It reads no text.
  """
  @callback check(content :: binary(), media_type :: String.t()) ::
              :ok | {:ok, %{pages: non_neg_integer()}} | {:error, reason()}

  @doc """
  The sections, or why the file is refused. A reader of files with pages also says how many pages there
  are and which have no text.
  """
  @callback read(content :: binary(), media_type :: String.t()) ::
              {:ok, [section()]}
              | {:ok, [section()], %{pages: pos_integer(), pages_without_text: [pos_integer()]}}
              | {:error, reason()}
end
