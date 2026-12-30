defmodule TejenteWeb.Mcp.Form do
  @moduledoc """
  The `form` tool (ADR-150): one action per use case of `Tejente.Knowledge.Forms`. It takes the permissions
  of works: `knowledge.work.read` to read and `knowledge.work.write` to write. Who sees an area, who
  prepares drafts there, who decides and what is told to who does not see it are rules of the use cases.
  """
  alias Tejente.Knowledge.Forms.Application.{
    Archive,
    Create,
    Get,
    GetSubmission,
    ListForms,
    Mark,
    Pause,
    Publish,
    Spam,
    Submissions,
    Submit,
    Update
  }

  alias Tejente.Knowledge.Shared.Application.Permissions
  alias TejenteWeb.Mcp.ToolKit

  use TejenteWeb, :verified_routes

  @read Permissions.fetch!("knowledge.work.read")
  @write Permissions.fetch!("knowledge.work.write")

  # {use case, the fields the action needs besides action}
  @reads %{
    "list" => {ListForms, []},
    "get" => {Get, ["id"]},
    "submissions" => {Submissions, ["id"]},
    "submission-get" => {GetSubmission, ["id"]}
  }
  @writes %{
    "create" => {Create, ["requestId", "area"]},
    "update" => {Update, ["requestId", "id"]},
    "publish" => {Publish, ["requestId", "id"]},
    "pause" => {Pause, ["requestId", "id"]},
    "archive" => {Archive, ["requestId", "id"]},
    "submit" => {Submit, ["requestId", "id", "data"]},
    "submission-process" => {{Mark, :process}, ["requestId", "id"]},
    "submission-spam" => {{Mark, :spam}, ["requestId", "id"]},
    "submission-delete" => {{Mark, :delete}, ["requestId", "id"]}
  }

  # several at once are listed before anything is done (FM52)
  def call(%{"action" => "submission-spam", "ids" => _} = args, session),
    do:
      dispatch(
        args,
        session,
        "submission-spam",
        {Spam, ["requestId", "ids"]},
        @write,
        true
      )

  def call(%{"action" => action} = args, session) when is_map_key(@reads, action),
    do: dispatch(args, session, action, Map.fetch!(@reads, action), @read, false)

  def call(%{"action" => action} = args, session) when is_map_key(@writes, action),
    do: dispatch(args, session, action, Map.fetch!(@writes, action), @write, true)

  def call(%{"action" => action}, session),
    do:
      ToolKit.failed(
        session,
        "invalid_input",
        ~s(form has no action "#{action}": action is list, get, create, update, publish, pause, ) <>
          "archive, submit, submissions, submission-get, submission-process, submission-spam " <>
          "or submission-delete."
      )

  def call(_args, session), do: ToolKit.missing(session, :form, "form", ["action"])

  defp dispatch(args, session, name, {use_case, required}, permission, write?) do
    case Enum.reject(required, &Map.has_key?(args, &1)) do
      [] ->
        ToolKit.call(session, Map.delete(args, "action"), run(use_case, session),
          permission: permission,
          write: write?,
          tool: :form,
          input: args,
          dates: ~w(since until)a
        )

      missing ->
        ToolKit.missing(session, :form, name, missing)
    end
  end

  # FM33: `get` also gives the address of the page to fill it in
  defp run(Get, session) do
    network = session.assigns.network

    fn d, actor, cmd ->
      with {:ok, form} <- Get.run(d, actor, cmd),
           do: {:ok, Map.put(form, :address, url(~p"/n/#{network}/forms/#{form.id}"))}
    end
  end

  defp run({Mark, mark}, _session),
    do: fn d, actor, cmd -> Mark.run(d, actor, Map.put(cmd, :mark, mark)) end

  defp run(use_case, _session), do: &use_case.run/3
end
