defmodule TejenteWeb.Mcp.Custody do
  @moduledoc """
  The `custody` tool (ADR-043): each action is one use case of `Tejente.Knowledge.Documents`, with its
  own capability. Recipients may arrive as names or e-mails: they are turned into actor ids here,
  so the knowledge context never calls the identity one and stores no address (MB8).
  """
  alias Tejente.Knowledge.Documents.Application.{
    CompleteUpload,
    Deposit,
    GetDocument,
    ListDocuments,
    RetireDocument,
    ShareDocument
  }

  alias Tejente.Knowledge.Shared.Application.Permissions
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias TejenteWeb.Directory
  alias TejenteWeb.Mcp.ToolKit
  alias TejenteWeb.{CustodyLimits, SignedLinks}

  @read Permissions.fetch!("knowledge.document.read")
  @write Permissions.fetch!("knowledge.document.write")
  @dates [:share_until, :retain_until, :since]

  @actions %{
    "deposit" => {Deposit, @write, true},
    "share" => {ShareDocument, @write, true},
    "retire" => {RetireDocument, @write, true},
    "list" => {ListDocuments, @read, false},
    "get" => {GetDocument, @read, false}
  }

  @needs %{
    "share" => ["documentId"],
    "retire" => ["documentId"],
    "get" => ["documentId"]
  }

  def call(%{"action" => action} = args, session) do
    case Map.fetch(@actions, action) do
      {:ok, {use_case, permission, write?}} ->
        call(args, session, action, use_case, permission, write?)

      :error ->
        unknown_action(session, action)
    end
  end

  # Without an action there is nothing to dispatch on: say which ones there are (ADR-049).
  def call(_args, session), do: ToolKit.missing(session, :custody, "custody", ["action"])

  defp call(args, session, action, use_case, permission, write?) do
    required = if write?, do: ["requestId" | @needs[action] || []], else: @needs[action] || []
    # a new document needs an area; a new version of one takes the area it has
    required =
      if action == "deposit" and not Map.has_key?(args, "documentId"),
        do: required ++ ["area"],
        else: required

    case Enum.reject(required, &Map.has_key?(args, &1)) do
      [] ->
        ToolKit.call(session, Map.delete(args, "action"), run(session, use_case),
          permission: permission,
          write: write?,
          dates: @dates,
          tool: :custody,
          input: args
        )

      missing ->
        ToolKit.missing(session, :custody, action, missing)
    end
  end

  defp unknown_action(session, action) do
    ToolKit.failed(
      session,
      "invalid_input",
      ~s(custody has no action "#{action}": action is deposit, list, get, share or retire.)
    )
  end

  defp run(session, use_case) do
    %{actor: key, network: network} = session.assigns
    opts = %{key: key.label || "web", key_id: key.id}

    fn d, actor, cmd ->
      with {:ok, cmd} <- Directory.resolve_recipients(key, network, cmd),
           do: perform(use_case, d, actor, cmd, opts, session)
    end
  end

  # A deposit that only announces its content answers with a link to send it to (CU13).
  defp perform(Deposit, d, actor, cmd, opts, session) do
    if cmd[:text] || cmd[:file],
      do: Deposit.run(d, actor, cmd, opts),
      else: upload_link(d, actor, cmd, opts, session)
  end

  defp perform(GetDocument, d, actor, cmd, opts, session) do
    with {:ok, %{download: true} = got} <- GetDocument.run(d, actor, cmd, opts) do
      # the size says at the link whether it is a large transfer (CU22)
      claims =
        Map.merge(opts, %{document_id: got.document_id, version: got.version, size: got.size})

      {:ok,
       got
       |> Map.delete(:download)
       |> Map.put(:download_url, link(:download, claims, actor, session))}
    end
  end

  # agents get how many match too (PG2), which the use case only counts when asked
  defp perform(ListDocuments, d, actor, cmd, opts, _session),
    do: ListDocuments.run(d, actor, Map.put(cmd, :with_total, true), opts)

  defp perform(use_case, d, actor, cmd, opts, _session), do: use_case.run(d, actor, cmd, opts)

  defp upload_link(d, actor, cmd, opts, session) do
    with :ok <- announced(cmd),
         cmd = Map.put_new(cmd, :media_type, MIME.from_path(cmd.name)),
         {:ok, _} <- Deposit.prepare(d, actor, cmd) do
      claims = %{
        key: opts.key,
        key_id: opts.key_id,
        cmd: Map.delete(cmd, :request_id),
        size: cmd.size,
        sha256: cmd.sha256,
        # the same request gives the same upload, so it is used once
        nonce: Base.url_encode64(:crypto.hash(:sha256, cmd.request_id), padding: false)
      }

      chunk = CustodyLimits.chunk_bytes()

      if cmd.size > chunk,
        do: {:ok, parts_link(claims, chunk, actor, session)},
        else:
          {:ok,
           %{
             upload_url: link(:upload, claims, actor, session),
             method: "PUT",
             expires_in_seconds: SignedLinks.age(:upload)
           }}
    end
  end

  # A file above the part size goes in parts (CU18, ADR-092): the address of a part has `{part}` where its
  # number goes.
  defp parts_link(claims, chunk, actor, session) do
    claims =
      Map.merge(claims, %{part_size: chunk, parts: CompleteUpload.parts(claims.size, chunk)})

    base = link(:chunked, claims, actor, session)

    %{
      part_url: base <> "/parts/{part}",
      part_method: "PUT",
      complete_url: base <> "/complete",
      complete_method: "POST",
      part_size: chunk,
      parts: claims.parts,
      expires_in_seconds: SignedLinks.age(:chunked)
    }
  end

  defp announced(%{name: _, size: _, sha256: _}), do: :ok

  defp announced(_cmd),
    do:
      {:error,
       DomainError.new(
         :content_required,
         "Send text or file, or name, size and sha256 to get an upload link"
       )}

  defp link(kind, claims, actor, session) do
    %{actor: key, network: network} = session.assigns
    claims = Map.merge(claims, %{actor: actor, user_id: Tejente.Shared.Actor.principal_id(key)})
    SignedLinks.url(kind, network, claims)
  end
end
