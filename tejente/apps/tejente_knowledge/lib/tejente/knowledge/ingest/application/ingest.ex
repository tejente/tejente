defmodule Tejente.Knowledge.Ingest.Application.Ingest do
  @moduledoc """
  ingest: turn a document into proposals (ADR-015). `ingest` only validates, stores the file and creates a job;
  `RunImports` (background) reads, segments, extracts, verifies, reconciles and
  proposes. Nothing imported is published directly, not even in open areas.

  `cmd` (snake_case): `request_id`, `area`, `source`
  (`location`, `file: %{content, name, media_type}`, `official`), `mode`
  (`:once | :pre_extracted`), `extract` (false = only keep the file),
  `document_state` (`:approved | :draft`; a draft is only kept), `context`
  (node ids), `effective_date`, `link_to` and `claims` (for `:pre_extracted`:
  `text`, `excerpt`, `excerpt_fingerprint`, optional `claim_type`, `tags`).
  Instead of `source.file`, `document_id` (and `version`, default latest) takes a document in
  custody that the actor may see (ADR-043): the location is `custody:<id>`.

  A file that is going to be read is checked before anything is kept or queued (ADR-099): its type, and
  for a PDF its signature, that it opens without a password and its number of pages.

  Returns `{:ok, %{status: :custodied, vault_ref, note}}`,
  `{:ok, %{status: :queued, job_id}}` or `{:ok, %{status: :rejected, violations}}`.
  """
  alias Tejente.Knowledge.Documents.Application.{CustodyEnd, Deposit, Limits, Source}
  alias Tejente.Knowledge.Ingest.Domain.ImportJob
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, ReadingError, VaultStore}
  alias Tejente.Knowledge.Shared.Domain.{DomainError, FileTypes, IsoDuration, TargetKind}

  @node ~r/^[a-z][a-z0-9-]*:.+$/

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> ingest(d, actor_id, cmd) end)

  defp writer!(d, actor_id) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    actor
  end

  defp ingest(d, actor_id, cmd) do
    key = Context.idempotency_key("ingest", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> ingest_new(d, writer!(d, actor_id), cmd, key)
      previous -> previous
    end
  end

  defp ingest_new(d, actor, cmd, key) do
    cmd = from_custody(d, actor, cmd)
    area = if Context.can_see_area?(d, actor, cmd.area), do: d.areas.get(d.scope, cmd.area)
    if area, do: Context.writable_area!(d, area)

    violations =
      cond do
        is_nil(area) ->
          [%{code: :area_not_found, message: "Area #{cmd.area} not found"}]

        not Context.level?(d, actor, area.id, :propose) ->
          [Context.below(actor, area.id, :propose)]

        true ->
          validate(d, actor, area, cmd)
      end

    if violations != [] do
      res = %{status: :rejected, violations: violations}
      :ok = d.idempotency.save(d.scope, key, res)
      res
    else
      cmd = readable!(d, area, cmd)
      cmd = custody_first(d, actor, area, cmd)

      # Vault first, outside the transaction: it is content-addressed, so a retry is harmless (ADR-009).
      ctx = Context.new(d, actor)

      VaultStore.keep(fn -> store(d, area, cmd) end, &commit(ctx, area, cmd, &1, key))
    end
  end

  # A record that holds a content takes the vault lock too (`VaultStore`).
  defp commit(%Context{deps: d} = ctx, area, cmd, stored, key) do
    locks = if stored, do: [area.id, CustodyEnd.vault_lock()], else: [area.id]
    d.uow.in_areas(d.scope, locks, &record(ctx, &1, area, cmd, stored, key))
  end

  # Nothing is kept or queued of a file that will not be read (IN19). Runs before any transaction.
  defp readable!(d, area, %{source: %{file: file} = source} = cmd) when is_map(file) do
    if cmd[:mode] == :pre_extracted or custody_only?(cmd) do
      cmd
    else
      types = d.reader.types()
      media_type = FileTypes.resolve(types, file.media_type, file.name)

      unless List.keymember?(types, media_type, 0),
        do: raise(ReadingError.new({:unsupported_media_type, media_type}))

      # EV4: what custody would refuse is refused first, without running anything on it
      if cmd[:document_id] == nil,
        do: :ok = Limits.check!(d.config, area, file.name, media_type, byte_size(file.content))

      check!(d, file.content, media_type)
      %{cmd | source: %{source | file: %{file | media_type: media_type}}}
    end
  end

  defp readable!(_d, _area, cmd), do: cmd

  defp check!(d, content, media_type) do
    max = d.config.ingest_max_pages

    case d.reader.check(content, media_type) do
      :ok -> :ok
      {:ok, %{pages: pages}} when pages <= max -> :ok
      {:ok, %{pages: pages}} -> raise ReadingError.new({:too_many_pages, pages, max})
      {:error, reason} -> raise ReadingError.new(reason)
    end
  end

  # The original is deposited in custody before anything is extracted from it (request 13, EV1): a
  # summary that loses a figure can always go back to the source. The same file in the same area is
  # the same document, and a retry answers the same deposit. The import then works on that document
  # and version, which is also what its fragments and its cost are attributed to.
  defp custody_first(d, actor, area, %{source: %{file: file}} = cmd) when is_map(file) do
    if cmd[:document_id] == nil and cmd[:mode] != :pre_extracted and not custody_only?(cmd) do
      deposit = %{
        request_id: "ingest:" <> cmd.request_id,
        area: area.id,
        title: file.name,
        file: file
      }

      case Deposit.run(d, actor.id, deposit) do
        {:ok, %{document_id: id, version: version}} ->
          cmd |> Map.put(:document_id, id) |> Map.put(:version, version)

        {:error, error} ->
          Context.fail!(error.code, error.message)
      end
    else
      cmd
    end
  end

  defp custody_first(_d, _actor, _area, cmd), do: cmd

  # A document in custody stands for the file: same path from here on.
  defp from_custody(d, actor, %{document_id: id} = cmd) when is_binary(id) do
    if cmd[:source][:file],
      do: Context.fail!(:invalid_input, "Give documentId or source.file, not both")

    if cmd[:extract] == false,
      do: Context.fail!(:invalid_input, "A document in custody is already kept")

    found = Source.read!(d, actor, id, cmd[:version])

    source =
      Map.merge(cmd[:source] || %{}, %{location: "custody:#{id}", file: found.file})

    cmd |> Map.put(:source, source) |> Map.put(:version, found.version)
  end

  defp from_custody(_d, _actor, cmd), do: cmd

  defp record(%Context{deps: d} = ctx, tx, area, cmd, stored, key) do
    VaultStore.if_kept(d, stored && stored.ref, fn ->
      res =
        if custody_only?(cmd),
          do: custody(ctx, tx, area, cmd, stored),
          else: queue(ctx, tx, area, cmd, stored)

      :ok = d.idempotency.save(tx, key, res)
      res
    end)
  end

  defp custody_only?(cmd), do: cmd[:extract] == false or cmd[:document_state] == :draft

  defp store(d, area, %{source: %{file: file}} = cmd) when is_map(file) do
    if cmd[:mode] != :pre_extracted do
      rule = custody_rule(area, file)

      VaultStore.put!(d, file.content, %{
        name: file.name,
        media_type: file.media_type,
        area: area.id,
        visibility: (rule && rule[:visibility]) || area.policy.default_visibility,
        retain_until: rule && IsoDuration.add(Context.now(d), IsoDuration.new!(rule.keep))
      })
    end
  end

  defp store(_d, _area, _cmd), do: nil

  defp custody(ctx, tx, area, cmd, stored) do
    Context.emit(ctx, tx, "FileCustodied", "vault:#{stored.ref}", area.id, %{
      location: cmd.source.location,
      fingerprint: stored.fingerprint
    })

    note =
      if cmd[:document_state] == :draft and cmd[:extract] != false,
        do: "Draft documents are kept but not extracted"

    Context.compact(%{status: :custodied, vault_ref: stored.ref, note: note})
  end

  defp queue(%Context{deps: d} = ctx, tx, area, cmd, stored) do
    job = %ImportJob{
      id: Context.next_id(d, "import"),
      area: area.id,
      actor: ctx.actor.id,
      mode: cmd[:mode] || :once,
      status: :pending,
      location: cmd.source.location,
      vault_ref: stored && stored.ref,
      document_id: cmd[:document_id],
      document_version: cmd[:document_id] && cmd[:version],
      media_type: cmd.source[:file] && cmd.source.file.media_type,
      context: cmd[:context] || [],
      effective_date: cmd[:effective_date],
      link_to: cmd[:link_to],
      official: cmd.source[:official],
      document_fingerprint: stored && stored.fingerprint,
      next_segment: 0,
      pre_extracted: cmd[:claims],
      attempts: 0,
      created_at: Context.now(d)
    }

    :ok = d.imports.save(tx, job)

    Context.emit(
      ctx,
      tx,
      "ImportStarted",
      "import:#{job.id}",
      area.id,
      Context.with_via(ctx.deps, %{
        location: job.location,
        mode: job.mode
      })
    )

    %{status: :queued, job_id: job.id}
  end

  defp validate(d, actor, area, cmd) do
    [
      source_violations(area, cmd),
      context_violations(cmd),
      link_violations(d, actor, cmd),
      custody_violations(area, cmd),
      claims_violations(cmd),
      claim_link_violations(d, actor, cmd)
    ]
    |> Enum.concat()
    |> Enum.map(fn {code, message} -> %{code: code, message: message} end)
  end

  defp source_violations(area, cmd) do
    [
      if(String.trim(get_in(cmd, [:source, :location]) || "") == "",
        do: {:source_required, "A source location is required"}
      ),
      if(
        (area.policy.level == :protected || area.policy.official_source) &&
          !get_in(cmd, [:source, :official]),
        do: {:official_source_required, "Area #{area.id} requires an official source"}
      )
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp context_violations(cmd) do
    for n <- cmd[:context] || [],
        not Regex.match?(@node, n),
        do: {:invalid_context, ~s("#{n}" is not a node id like "project:benimaclet")}
  end

  defp link_violations(d, actor, %{link_to: id}) when is_binary(id) do
    target = d.claims.get(d.scope, id)

    if !target or !Context.can_see?(d, actor, target),
      do: [{:link_not_found, "Claim #{id} not found"}],
      else: []
  end

  defp link_violations(_d, _actor, _cmd), do: []

  # The links a `pre_extracted` claim brings (L10): each names another claim of the same call by
  # position, or a claim of the network the caller can see, with a type a person could give.
  @link_types [:depends_on, :uses, :applies]
  @max_claim_links 3

  defp claim_link_violations(d, actor, %{mode: :pre_extracted, claims: claims})
       when is_list(claims) do
    count = length(claims)

    for {c, i} <- Enum.with_index(claims),
        {link, k} <- Enum.with_index(c[:links] || []),
        violation <- link_violation(d, actor, {i, k, link}, count),
        do: violation
  end

  defp claim_link_violations(_d, _actor, _cmd), do: []

  defp link_violation(d, actor, {i, k, link}, count) do
    where = "Claim #{i}, link #{k}"

    List.wrap(
      if(k >= @max_claim_links,
        do: {:invalid_link, "#{where}: at most #{@max_claim_links} links a claim"}
      )
    ) ++
      List.wrap(
        if(to_atom(link[:type]) not in @link_types,
          do: {:invalid_link, "#{where}: type is depends_on, uses or applies"}
        )
      ) ++ target_problem(d, actor, link[:to], i, count, where)
  end

  defp target_problem(_d, _actor, to, i, count, where) when is_integer(to) do
    cond do
      to == i -> [{:invalid_link, "#{where}: a claim cannot link to itself"}]
      to < 0 or to >= count -> [{:invalid_link, "#{where}: there is no claim #{to} in this call"}]
      true -> []
    end
  end

  defp target_problem(d, actor, to, _i, _count, where) when is_binary(to) do
    target = d.claims.get(d.scope, to)

    if !target or !Context.can_see?(d, actor, target),
      do: [{:link_not_found, "#{where}: claim #{to} not found"}],
      else: []
  end

  defp target_problem(_d, _actor, _to, _i, _count, where),
    do: [{:invalid_link, "#{where}: to is the position of a claim in this call or a claim id"}]

  defp to_atom(type) when is_atom(type), do: type

  defp to_atom(type) when is_binary(type),
    do: Enum.find(@link_types, &(Atom.to_string(&1) == type))

  defp to_atom(_type), do: nil

  defp custody_violations(area, cmd) do
    file = get_in(cmd, [:source, :file])

    cond do
      not custody_only?(cmd) ->
        []

      # IN23: nothing is kept of a pre_extracted call, so there is nothing to only keep
      cmd[:mode] == :pre_extracted ->
        [
          {:pre_extracted_not_kept,
           "Mode pre_extracted proposes your claims and keeps no file: to propose them remove " <>
             "extract: false and documentState draft; to only keep the file remove mode and claims"}
        ]

      !file ->
        [{:file_required, "Keeping a document in the vault needs the file"}]

      !custody_rule(area, file) ->
        [{:file_type_not_kept, "Area #{area.id} does not keep #{file.name}"}]

      true ->
        []
    end
  end

  defp claims_violations(cmd) do
    claims = cmd[:claims] || []

    cond do
      (cmd[:mode] || :once) == :pre_extracted ->
        if(claims == [], do: [{:claims_required, "pre_extracted needs claims"}], else: []) ++
          (claims |> Enum.with_index() |> Enum.flat_map(&claim_violations/1))

      claims != [] ->
        [{:claims_not_allowed, "Claims are only accepted in pre_extracted mode"}]

      true ->
        []
    end
  end

  defp claim_violations({c, i}) do
    cond do
      String.trim(c[:text] || "") == "" or String.trim(c[:excerpt] || "") == "" ->
        [{:invalid_claim, "Claim #{i} needs text and excerpt"}]

      TargetKind.fingerprint(c.excerpt) != c[:excerpt_fingerprint] ->
        [{:fingerprint_mismatch, "Claim #{i}: the excerpt does not match its fingerprint"}]

      true ->
        []
    end
  end

  @doc "Retention rule of the area for this file, matched by extension or media type (\"*\" matches all)."
  def custody_rule(area, file) do
    ext =
      if String.contains?(file.name, "."),
        do: file.name |> String.split(".") |> List.last() |> String.downcase(),
        else: ""

    Enum.find(area.policy.retention, &(&1.file_type in ["*", ext, file.media_type]))
  end
end
