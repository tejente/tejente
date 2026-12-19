defmodule Tejente.Knowledge.Documents.Application.Notices do
  @moduledoc false
  # CU8: the recipients of a document are told, through the notices outbox, in the transaction of
  # the change. The summary carries no title: digests may go to a log or a shared webhook.
  alias Tejente.Knowledge.Shared.Application.Context

  def tell(%Context{} = ctx, tx, event, document, recipients) do
    summary = "#{event.type}: #{document.id} in #{document.area}"
    Enum.each(recipients, &Context.notify(ctx, tx, &1, event, summary))
  end

  @doc "Who is named now."
  def recipients(document, now) do
    for entry <- document.share_with,
        entry.until == nil or DateTime.compare(entry.until, now) == :gt,
        do: entry.to
  end
end
