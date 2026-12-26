defmodule TejenteWeb.UnsubscribeHTML do
  @moduledoc "The public page that stops the mails of a workflow (WF53, ADR-125): its own head, no LiveView."
  use TejenteWeb, :html

  alias TejenteWeb.Layouts

  embed_templates "unsubscribe_html/*"
end
