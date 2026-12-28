defmodule TejenteWeb.Net do
  @moduledoc """
  How a screen calls the core (WB4): `run/4` runs a use case as the member of the network of the
  socket (`NetScope` set `deps` and `member`), after checking the capability the screen needs;
  `write/4` adds a `request_id`, so a double click is the same request. No logic here or in the
  screens: they show what the use case answers.

  The capability is a ceiling (ADR-034). The domain rules (visibility, ownership, delegations) are
  still checked by the use case; a user with `knowledge.claim.decide` only decides where it is the
  owner.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias Tejente.Knowledge.Documents.Application.PendingDocuments
  alias Tejente.Knowledge.Search.Application.ListPending
  alias Tejente.Knowledge.Shared.Application.Permissions
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Application.CountStanding
  alias Tejente.Shared.Authorization
  alias TejenteWeb.Composition

  @p_area Permissions.fetch!("knowledge.area.read")
  @p_read Permissions.fetch!("knowledge.claim.read")
  @p_explore Permissions.fetch!("knowledge.claim.explore")
  @p_propose Permissions.fetch!("knowledge.claim.propose")
  @p_decide Permissions.fetch!("knowledge.claim.decide")
  @p_dispute Permissions.fetch!("knowledge.claim.dispute")
  @p_ingest Permissions.fetch!("knowledge.claim.ingest")
  @p_subscribe Permissions.fetch!("knowledge.claim.subscribe")
  @p_gap Permissions.fetch!("knowledge.gap.report")
  @p_link Permissions.fetch!("knowledge.graph.link")
  @p_document Permissions.fetch!("knowledge.document.read")
  @p_document_write Permissions.fetch!("knowledge.document.write")
  @p_work_read Permissions.fetch!("knowledge.work.read")
  @p_workflow_read Permissions.fetch!("knowledge.workflow.read")
  @p_work_write Permissions.fetch!("knowledge.work.write")
  @p_skill_read Permissions.fetch!("knowledge.skill.read")
  @p_entity_read Permissions.fetch!("knowledge.entity.read")
  @p_entity_write Permissions.fetch!("knowledge.entity.write")
  @p_pointer_read Permissions.fetch!("knowledge.pointer.read")
  @p_pointer_write Permissions.fetch!("knowledge.pointer.write")

  @capabilities %{
    area_read: @p_area,
    claim_read: @p_read,
    claim_explore: @p_explore,
    claim_propose: @p_propose,
    claim_decide: @p_decide,
    claim_dispute: @p_dispute,
    claim_ingest: @p_ingest,
    claim_subscribe: @p_subscribe,
    gap_report: @p_gap,
    graph_link: @p_link,
    document_read: @p_document,
    document_write: @p_document_write,
    work_read: @p_work_read,
    work_write: @p_work_write,
    workflow_read: @p_workflow_read,
    skill_read: @p_skill_read,
    entity_read: @p_entity_read,
    entity_write: @p_entity_write,
    pointer_read: @p_pointer_read,
    pointer_write: @p_pointer_write
  }

  @type capability ::
          :area_read
          | :claim_read
          | :claim_explore
          | :claim_propose
          | :claim_decide
          | :claim_dispute
          | :claim_ingest
          | :claim_subscribe
          | :gap_report
          | :graph_link
          | :document_read
          | :document_write
          | :work_read
          | :work_write
          | :workflow_read
          | :skill_read
          | :entity_read
          | :entity_write
          | :pointer_read
          | :pointer_write

  @spec run(
          Phoenix.LiveView.Socket.t(),
          capability(),
          (term(), String.t(), map() -> term()),
          map()
        ) ::
          term()
  def run(socket, capability, use_case, cmd \\ %{}) do
    with :ok <- authorize(socket, capability),
         do: use_case.(socket.assigns.deps, socket.assigns.member.id, cmd)
  end

  @doc """
  Like `run/4` for `start_async`: checks the capability now and answers the read to run in the
  task, which takes from the socket only what it needs.
  """
  def later(socket, capability, use_case, cmd) do
    with :ok <- authorize(socket, capability) do
      %{deps: deps, member: %{id: actor_id}} = socket.assigns
      {:ok, fn -> use_case.(deps, actor_id, cmd) end}
    end
  end

  @doc "Like `run/4`, with a fresh `request_id` unless the command has one (the screen keeps it across retries)."
  def write(socket, capability, use_case, cmd) do
    with :ok <- authorize(socket, capability) do
      cmd = Map.put_new_lazy(cmd, :request_id, &request_id/0)
      use_case.(socket.assigns.deps, socket.assigns.member.id, cmd)
    end
  end

  @doc "Whether the current user holds the capability (for hiding buttons)."
  @spec can?(Phoenix.LiveView.Socket.t(), capability()) :: boolean()
  def can?(%{assigns: %{current_actor: actor}}, capability),
    do: Authorization.allowed?(actor, permission(capability))

  @doc "What `me` has to decide (proposals, disputes and open gaps of its areas): the counter of the nav."
  def documents_count(deps, member_id, actor) do
    with true <- Authorization.allowed?(actor, Permissions.fetch!("knowledge.document.read")),
         {:ok, %{pending: pending}} <- PendingDocuments.run(deps, member_id, %{}, %{key: "web"}) do
      pending
    else
      _ -> 0
    end
  end

  @doc "The standing works the member sees, for the nav; `nil` when they cannot read work (the entry is hidden)."
  def work_count(deps, member_id, actor) do
    with true <- Authorization.allowed?(actor, @p_work_read),
         {:ok, total} <- CountStanding.run(deps, member_id) do
      total
    else
      _ -> nil
    end
  end

  def inbox_count(deps, me, actor) do
    if Authorization.allowed?(actor, @p_explore) do
      case ListPending.run(deps, me.id, %{count_only: true}) do
        {:ok, %{total: total}} -> total
        _ -> 0
      end
    else
      0
    end
  end

  @doc "The same counter for a network the screen is not in (the picker): `nil` if it cannot be read."
  def pending(network, %Tejente.Shared.Actor{} = actor) do
    if Authorization.allowed?(actor, @p_explore) do
      with {:ok, config, _status} <- Composition.load_config(network),
           deps = Composition.deps(network, config, caller: %{actor: "system"}),
           {:ok, me} <-
             Tejente.Knowledge.Shared.Application.Me.run(
               deps,
               Tejente.Shared.Actor.principal_id(actor)
             ) do
        inbox_count(deps, me, actor)
      else
        _ -> nil
      end
    else
      nil
    end
  end

  def request_id, do: "web-" <> Base.url_encode64(:crypto.strong_rand_bytes(12), padding: false)

  @doc "The message of an error of the core in the active language (domain `errors`)."
  @spec message(DomainError.t() | term()) :: String.t()
  def message(%DomainError{code: :pdf_too_many_pages, details: %{pages: pages, max: max}}) do
    dgettext(
      "errors",
      "The PDF has %{pages} pages and at most %{max} are read: split it and send the parts.",
      pages: pages,
      max: max
    )
  end

  def message(%DomainError{code: :invalid_input, details: %{reason_without_change: true}}) do
    dgettext(
      "errors",
      "Nothing changed, so the reason was not kept: somebody may have done it already. Leave it as a note."
    )
  end

  def message(%DomainError{code: code, message: message}), do: Map.get(messages(), code, message)
  def message(_other), do: dgettext("errors", "The action could not be completed.")

  defp authorize(socket, capability) do
    if can?(socket, capability) do
      :ok
    else
      {:error, DomainError.new(:forbidden, "Missing #{permission(capability)}")}
    end
  end

  defp permission(capability), do: Map.fetch!(@capabilities, capability)

  defp messages do
    %{
      forbidden: dgettext("errors", "You are not allowed to do that."),
      nothing_to_undo:
        dgettext("errors", "There is nothing to undo: the claim has changed meanwhile."),
      undo_expired:
        dgettext("errors", "More than 7 days have passed: it can no longer be undone."),
      undo_not_possible: dgettext("errors", "This decision cannot be undone."),
      not_found: dgettext("errors", "Not found."),
      network_suspended: dgettext("errors", "The network is suspended: it can only be read."),
      network_ai_key:
        dgettext(
          "errors",
          "The network's own OpenRouter key does not work, so its AI is stopped. Its administrators can check it in Settings, AI."
        ),
      network_ai_key_missing:
        dgettext(
          "errors",
          "The network is not fully set up: it needs its own OpenRouter key for its AI to work. Its administrators can add it in Settings, AI."
        ),
      ai_credit_exhausted:
        dgettext(
          "errors",
          "The AI credit of this network is spent, so its AI is stopped. Its administrators can add their own OpenRouter key in Settings, AI."
        ),
      instance_ai_credit_exhausted:
        dgettext(
          "errors",
          "The monthly AI limit of the instance has been reached, so the AI of this network is stopped. Its administrators can add their own OpenRouter key in Settings, AI."
        ),
      ai_credit_unavailable:
        dgettext(
          "errors",
          "The AI credit of this network cannot be checked now, so nothing was sent. Try again later."
        ),
      duplicate_request: dgettext("errors", "That action had already been sent."),
      invalid_transition:
        dgettext("errors", "That can no longer be done: someone changed it before."),
      internal_error: dgettext("errors", "The server could not complete the action."),
      area_retiring: dgettext("errors", "The area is being retired: it can only be read."),
      cycle: dgettext("errors", "It would create a cycle of dependencies."),
      invalid_target: dgettext("errors", "It cannot be done with a card in that state."),
      invalid_source: dgettext("errors", "It cannot be done with a card in that state."),
      reason_required: dgettext("errors", "Write the reason."),
      against_required: dgettext("errors", "Choose the other statement."),
      question_required: dgettext("errors", "Write the question."),
      unknown_assignee: dgettext("errors", "That person or agent is not in the network."),
      forbidden_data: dgettext("errors", "The text contains data that the area does not allow."),
      invalid_input: dgettext("errors", "Check the data of the form."),
      skill_archived: dgettext("errors", "That skill is archived."),
      area_not_found: dgettext("errors", "The area was not found."),
      gone: dgettext("errors", "That entity was deleted."),
      unknown_type: dgettext("errors", "That type is not declared in the area."),
      duplicate_external_id:
        dgettext("errors", "Another entity of that type already has that identifier."),
      entity_merged: dgettext("errors", "That entity was merged into another one."),
      type_in_use: dgettext("errors", "The type still has entities: it cannot be retired."),
      unsupported_media_type:
        dgettext(
          "errors",
          "Only text, Markdown and PDF can be read: convert the file to one of them."
        ),
      not_text:
        dgettext("errors", "The file is not UTF-8 text: save it as UTF-8 and send it again."),
      file_not_pdf:
        dgettext(
          "errors",
          "The file is not a PDF although it says so: send the real PDF, or give it its right type."
        ),
      pdf_damaged: dgettext("errors", "The PDF is damaged: export it again and send that copy."),
      pdf_password:
        dgettext("errors", "The PDF asks for a password: send a copy saved without one."),
      pdf_no_text:
        dgettext(
          "errors",
          "The PDF has no text, it is probably a scan: send a copy with text that can be selected."
        ),
      pdf_too_much_text:
        dgettext("errors", "The PDF holds too much text: split it and send the parts."),
      pdf_unreadable:
        dgettext(
          "errors",
          "The PDF could not be read within the limits of the server: export it again or split it."
        ),
      reader_busy:
        dgettext("errors", "The server is reading other documents: send it again in a moment."),
      reader_unavailable: dgettext("errors", "This server cannot read this kind of file now.")
    }
  end
end
