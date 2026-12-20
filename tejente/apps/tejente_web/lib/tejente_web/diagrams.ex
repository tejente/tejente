defmodule TejenteWeb.Diagrams do
  @moduledoc """
  The pictures of a workflow and of a case (DG1–DG12, ADR-090): read with the use cases that answer
  `workflow get` and `workflow case-get`, drawn from the live data with what the caller may see, and kept
  nowhere. Both edges use it: the `workflow` tool and the signed link, which calls it again when it is
  opened.

  A session is `%{deps, member_id, actor, network}`: the member of the network and the key behind the call.
  """
  alias Tejente.Knowledge.Cases.Application.Get, as: CaseGet
  alias Tejente.Knowledge.Shared.Application.Permissions
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Workflows.Application.Get
  alias Tejente.Networks.Memberships.Application.ListDirectory
  alias Tejente.Networks.Memberships.Application.Permissions, as: MemberPermissions
  alias Tejente.Shared.Authorization
  alias TejenteWeb.Diagrams.{CaseSheet, Renderer, WorkflowSheet}
  alias TejenteWeb.SignedLinks

  @workflow_read Permissions.fetch!("knowledge.workflow.read")
  @work_read Permissions.fetch!("knowledge.work.read")
  @member_read MemberPermissions.fetch!("networks.member.read")

  # the title of what hangs from a case takes the permission to read that kind of thing
  @titles [
    claim: Permissions.fetch!("knowledge.claim.read"),
    document: Permissions.fetch!("knowledge.document.read"),
    pointer: Permissions.fetch!("knowledge.pointer.read")
  ]

  @doc "What a key needs for each picture: the same as for `workflow get` and `case-get`."
  def permissions(:workflow), do: [@workflow_read]
  def permissions(:case), do: [@workflow_read, @work_read]

  @doc """
  `{:ok, %{png, id}}`: the picture of the workflow or the case `params` name (`id`, or `area` for a
  workflow), with its labels in `language`, and the id it is of.
  """
  def picture(session, kind, params, language) do
    with {:ok, sheet} <- sheet(session, kind, params, language),
         {:ok, png} <- Renderer.render(sheet) do
      {:ok, %{png: png, id: sheet.id}}
    end
  end

  @doc "The SVG that `picture/4` draws, at the size it is drawn."
  def sheet(session, kind, params, language) do
    with {:ok, view} <- view(session, kind, params) do
      opts = %{names: names(session), date: today(session.deps)}

      sheet =
        Gettext.with_locale(TejenteWeb.Gettext, language, fn ->
          fit(&template(kind, view, Map.put(opts, :max_lines, &1)))
        end)

      {:ok, Map.put(sheet, :id, view.id)}
    end
  end

  defp template(:workflow, view, opts), do: WorkflowSheet.svg(view, opts)
  defp template(:case, view, opts), do: CaseSheet.svg(view, opts)

  @doc """
  The sheet at twice its size, or less where the cap asks for it; only when not even its natural size
  fits are long texts cut (to 4, 2 and 1 lines), and the sheet says so. `draw` takes the lines allowed.
  """
  def fit(draw) do
    sheet =
      Enum.reduce_while([nil, 4, 2, 1], nil, fn max_lines, _ ->
        sheet = draw.(max_lines)
        if zoom(sheet) >= 1.0, do: {:halt, sheet}, else: {:cont, sheet}
      end)

    Map.put(sheet, :zoom, zoom(sheet))
  end

  defp zoom(%{width: width, height: height}) do
    Enum.min([
      2.0,
      (Renderer.max_side() - 1) / max(width, height),
      # a pixel less on each side: the size drawn is rounded
      :math.sqrt(Renderer.max_pixels() / ((width + 1) * (height + 1)))
    ])
  end

  @doc "A link that draws the same picture again for five minutes (DG10): `{url, expires_at}`."
  def link(session, kind, id, language) do
    claims = %{
      user_id: Tejente.Shared.Actor.principal_id(session.actor),
      actor: session.member_id,
      key_id: session.actor.id,
      kind: kind,
      id: id,
      language: language
    }

    expires_at = DateTime.add(DateTime.utc_now(), SignedLinks.age(:diagram))
    {SignedLinks.url(:diagram, session.network, claims), DateTime.truncate(expires_at, :second)}
  end

  # ── what is drawn ───────────────────────────────────────────────────────────

  defp view(session, :workflow, params) do
    case Get.run(session.deps, session.member_id, Map.take(params, [:id, :area])) do
      {:ok, %{phases: _} = view} ->
        {:ok, view}

      {:ok, %{state: :archived} = view} ->
        {:error,
         DomainError.new(:not_found, "Workflow #{view.id} is archived: it is no longer drawn")}

      {:ok, view} ->
        {:error, DomainError.new(:not_found, "Workflow #{view.id} has no approved version")}

      # a hidden area and a missing one answer alike, as every other thing not seen
      {:error, %DomainError{code: :area_not_found} = error} ->
        {:error, %{error | code: :not_found}}

      error ->
        error
    end
  end

  defp view(session, :case, params) do
    titles = for {type, permission} <- @titles, allowed?(session, permission), do: type
    cmd = %{id: params[:id], with_diagram: true, with_titles: titles}
    CaseGet.run(session.deps, session.member_id, cmd)
  end

  # names are the directory's (`member list`); without that permission the picture says the actor ids
  defp names(session) do
    with true <- allowed?(session, @member_read),
         {:ok, %{members: members}} <-
           ListDirectory.run(%{actor: session.actor, network: session.network}) do
      Map.new(members, &{&1.actor_id, &1.name})
    else
      _ -> %{}
    end
  end

  defp allowed?(session, permission), do: Authorization.allowed?(session.actor, permission)

  defp today(deps), do: deps.clock.now(deps.scope) |> DateTime.to_date()
end
