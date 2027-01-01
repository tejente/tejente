defmodule TejenteWeb.Mcp.Tools do
  @moduledoc """
  The 12 MCP tools: each is a thin adapter over one use case,
  run as the member of the network of the endpoint. See `ToolKit` for what surrounds the call.
  Declared in `TejenteWeb.Mcp.Router`; the function of a tool is named like it.
  """
  alias Tejente.Knowledge.Claims.Application.{Decide, MoveClaim, Propose}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Documents.Application.PendingDocuments
  alias Tejente.Knowledge.Entities.Application.Catalog
  alias Tejente.Knowledge.Gaps.Application.{ExpectQuestions, ReportGap, UpdateGap}
  alias Tejente.Knowledge.Graph.Application.{FindPaths, Link, Neighbourhood}
  alias Tejente.Knowledge.History.Application.{CatchUp, History, Trace}
  alias Tejente.Knowledge.Ingest.Application.{DropLink, Ingest, ListImports}
  alias Tejente.Knowledge.Onboarding.Application.Discover, as: DiscoverOnboarding
  alias Tejente.Knowledge.Pending.Application.PendingHandoffs
  alias Tejente.Knowledge.Search.Application.{Explore, GetClaim, ListClaims, Search}
  alias Tejente.Knowledge.Shared.Application.{AiCosts, Permissions}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Shared.Infrastructure.NoLlm
  alias Tejente.Knowledge.Skills.Application.DiscoverSetup
  alias Tejente.Knowledge.Subscriptions.Application.{ListAreas, ListSubscriptions, Subscribe}
  alias TejenteWeb.CustodyLimits
  alias TejenteWeb.Mcp.Access
  alias TejenteWeb.Mcp.AdminLog
  alias TejenteWeb.Mcp.AgentKey
  alias TejenteWeb.Mcp.Custody
  alias TejenteWeb.Mcp.Entity
  alias TejenteWeb.Mcp.Form
  alias TejenteWeb.Mcp.Handoff
  alias TejenteWeb.Mcp.Help
  alias TejenteWeb.Mcp.Listen
  alias TejenteWeb.Mcp.Member
  alias TejenteWeb.Mcp.Onboarding
  alias TejenteWeb.Mcp.Pending
  alias TejenteWeb.Mcp.Picture
  alias TejenteWeb.Mcp.Pointer
  alias TejenteWeb.Mcp.Role
  alias TejenteWeb.Mcp.Secret
  alias TejenteWeb.Mcp.Skill
  alias TejenteWeb.Mcp.ToolKit
  alias TejenteWeb.Mcp.WhoKnows
  alias TejenteWeb.Mcp.Work
  alias TejenteWeb.Mcp.Workflow

  alias Tejente.Networks.Memberships.Application.ListMembers
  alias Tejente.Networks.Networks.Application.GetCreationDate

  alias Tejente.Networks.Settings.Application.{
    AdminAreas,
    CreateArea,
    RequestAreaRetirement,
    RolesInUse,
    UpdateArea,
    UpdateAreaVisibility
  }

  alias Tejente.Networks.Settings.Application.Permissions, as: AreaPermissions

  require Logger

  @p_area Permissions.fetch!("knowledge.area.read")
  @p_read Permissions.fetch!("knowledge.claim.read")
  @p_audit Permissions.fetch!("knowledge.claim.audit")
  @p_explore Permissions.fetch!("knowledge.claim.explore")
  @p_propose Permissions.fetch!("knowledge.claim.propose")
  @p_decide Permissions.fetch!("knowledge.claim.decide")
  @p_dispute Permissions.fetch!("knowledge.claim.dispute")
  @p_ingest Permissions.fetch!("knowledge.claim.ingest")
  @p_subscribe Permissions.fetch!("knowledge.claim.subscribe")
  @p_gap Permissions.fetch!("knowledge.gap.report")
  @p_link Permissions.fetch!("knowledge.graph.link")
  @p_work_read Permissions.fetch!("knowledge.work.read")
  @p_documents Permissions.fetch!("knowledge.document.read")
  @p_handoffs Permissions.fetch!("knowledge.handoff.read")
  @p_area_manage AreaPermissions.fetch!("networks.area.manage")

  def whoami(_args, session) do
    a = session.assigns

    who =
      a.actor
      |> TejenteWeb.ActorJSON.render()
      |> Map.merge(%{
        network: a.network,
        network_status: a.network_status,
        actor: a.member,
        admin: a.member_admin,
        build: TejenteWeb.BuildInfo.info()
      })
      |> pending_documents(session)
      |> pending_handoffs(session)
      |> pending_line(session)
      |> onboarding_offer(session)
      |> network_skill(session)
      |> entity_catalog(session)
      |> listen_offer(session)
      |> indexing(session)

    {:reply, Phantom.Tool.structured(ToolKit.output(who)), session}
  end

  # the indexes of an imported network are still being rebuilt (ADR-158)
  defp indexing(who, %{assigns: %{deps: d}}) do
    case d.network_status.indexing(d.scope) do
      nil -> who
      pending -> Map.put(who, :indexing, pending)
    end
  end

  # OG4-OG8: what there is to offer of the onboarding, if anything. As the network skill below, `whoami` never
  # fails because of it. When the network was created is only asked for an administrator.
  defp onboarding_offer(who, %{assigns: a} = session) do
    with true <- ToolKit.allowed?(session, @p_read),
         {:ok, %{} = found} <- DiscoverOnboarding.run(a.deps, a.member.id, onboarding_dates(a)) do
      Map.put(who, :onboarding, found)
    else
      # a deleted network is the one refusal to expect
      {:error, %DomainError{code: code}} when code != :not_found ->
        onboarding_failed(who, a.network, Atom.to_string(code))

      _ ->
        who
    end
  rescue
    error -> onboarding_failed(who, a.network, Exception.message(error))
  catch
    kind, reason -> onboarding_failed(who, a.network, inspect({kind, reason}))
  end

  defp onboarding_dates(a) do
    {:ok, created_at} =
      if a.member_admin, do: GetCreationDate.run(%{network: a.network}), else: {:ok, nil}

    %{joined_at: a.member_joined_at, network_created_at: created_at}
  end

  defp onboarding_failed(who, network, why) do
    Logger.warning("whoami of #{network} left out the onboarding: #{why}")
    who
  end

  # SS19: whether this agent is missing the skill of the network or carries an old one. A key that may not
  # read skills gets no mention, and `whoami`, which every connection calls, never fails because of it.
  defp network_skill(who, %{assigns: a} = session) do
    with true <- ToolKit.allowed?(session, Skill.read_permission()),
         {:ok, %{} = found} <-
           DiscoverSetup.run(a.deps, a.member.id, %{
             key: a.actor.label || "web",
             key_id: a.actor.id
           }) do
      Map.put(who, :network_skill, found)
    else
      _ -> who
    end
  rescue
    error -> network_skill_failed(who, a.network, Exception.message(error))
  catch
    kind, reason -> network_skill_failed(who, a.network, inspect({kind, reason}))
  end

  defp network_skill_failed(who, network, why) do
    Logger.warning("whoami of #{network} left out the network skill: #{why}")
    who
  end

  # SPRINT-023: what kinds of thing there are to look for, by area, in the areas this caller sees. A key
  # that may not read entities is not told that they exist.
  defp entity_catalog(who, %{assigns: a} = session) do
    with true <- ToolKit.allowed?(session, Entity.read_permission()),
         {:ok, [_ | _] = areas} <- Catalog.run(a.deps, a.member.id) do
      Map.put(who, :entities, areas)
    else
      _ -> who
    end
  end

  # MC19: a suggestion, never an order: what makes it happen is the person's word to their agent.
  defp listen_offer(who, %{assigns: %{wake_on_handoff: true, actor: %{kind: :agent}}} = session) do
    if ToolKit.allowed?(session, @p_handoffs) do
      Map.put(who, :listen, %{
        enabled: true,
        suggestion:
          "You asked to be woken on handoffs. If your user's instructions allow it, call " <>
            "listen install (first time) or listen start."
      })
    else
      who
    end
  end

  defp listen_offer(who, _session), do: who

  def help(args, session), do: Help.call(args, session)
  def onboarding(args, session), do: Onboarding.call(args, session)
  def listen(args, session), do: Listen.call(args, session)
  def custody(args, session), do: Custody.call(args, session)
  def secret(args, session), do: Secret.call(args, session)
  def work(args, session), do: Work.call(args, session)
  def pending(args, session), do: Pending.call(args, session)
  def skill(args, session), do: Skill.call(args, session)
  def access(args, session), do: Access.call(args, session)
  def entity(args, session), do: Entity.call(args, session)
  def pointer(args, session), do: Pointer.call(args, session)
  def workflow(args, session), do: Workflow.call(args, session)
  def form(args, session), do: Form.call(args, session)
  def handoff(args, session), do: Handoff.call(args, session)
  def who_knows(args, session), do: WhoKnows.call(args, session)
  def role(args, session), do: Role.call(args, session)

  defp pending_handoffs(who, %{assigns: a} = session) do
    with true <- ToolKit.allowed?(session, @p_handoffs),
         {:ok, %{pending: pending}} <-
           PendingHandoffs.run(a.deps, a.member.id, %{}, Handoff.options(session)) do
      Map.put(who, :pending_handoffs, pending)
    else
      _ -> who
    end
  end

  # PN25: that something waits, how much and what is most urgent. The list is `pending`'s.
  defp pending_line(who, session) do
    case Pending.headline(session) do
      {:ok, %{total: total} = line} when total > 0 -> Map.put(who, :pending, line)
      _ -> who
    end
  end

  # An agent without MCP events learns here that something waits for it (CU15).
  defp pending_documents(who, %{assigns: a} = session) do
    with true <- ToolKit.allowed?(session, @p_documents),
         {:ok, %{pending: pending}} <-
           PendingDocuments.run(a.deps, a.member.id, %{}, %{
             key: a.actor.label || "web",
             key_id: a.actor.id
           }) do
      Map.put(who, :pending_documents, pending)
    else
      _ -> who
    end
  end

  def list_areas(%{"action" => "diagram"} = args, session),
    do: Picture.call(args, session, :list_areas, :areas)

  def list_areas(args, session) do
    ToolKit.call(
      session,
      args,
      fn d, actor, cmd ->
        with {:ok, areas} <- ListAreas.run(d, actor, cmd),
             do: {:ok, %{areas: with_entity_types(areas, d, actor, session)}}
      end,
      permission: @p_area,
      tool: :list_areas
    )
  end

  # Each area says which entity types it declares and how many entities each has: only to a key that reads
  # entities, and only of the areas the caller sees (the list is already theirs).
  defp with_entity_types(areas, d, actor, session) do
    with true <- ToolKit.allowed?(session, Entity.read_permission()),
         {:ok, catalog} <- Catalog.run(d, actor) do
      by_area = Map.new(catalog, &{&1.area, &1.types})
      Enum.map(areas, &put_entity_types(&1, by_area[&1.id]))
    else
      _ -> areas
    end
  end

  defp put_entity_types(summary, nil), do: summary
  defp put_entity_types(summary, types), do: Map.put(summary, :entity_types, types)

  def get_claim(args, session),
    do: ToolKit.call(session, args, &GetClaim.run/3, permission: @p_read, tool: :get_claim)

  def list_claims(args, session) do
    ToolKit.call(session, args, &ListClaims.run/3,
      permission: @p_read,
      dates: [:from, :until],
      tool: :list_claims
    )
  end

  def list_imports(args, session) do
    ToolKit.call(session, args, &imports_with_cost/3, permission: @p_ingest, tool: :list_imports)
  end

  # Each import says what its model calls cost so far (AI9): total, extraction and embeddings.
  defp imports_with_cost(d, actor, cmd) do
    with {:ok, %{imports: imports} = result} <- ListImports.run(d, actor, cmd) do
      costs = AiCosts.job_costs(d.scope, Enum.map(imports, & &1.id))
      {:ok, %{result | imports: Enum.map(imports, &put_cost(&1, costs[&1.id]))}}
    end
  end

  defp put_cost(job, nil),
    do: Map.put(job, :cost, %{usd: 0.0, extraction: 0.0, embeddings: 0.0, calls: 0})

  defp put_cost(job, c) do
    usd = &(&1 |> Kernel.||(Decimal.new(0)) |> Decimal.to_float() |> Float.round(6))

    Map.put(job, :cost, %{
      usd: usd.(c.cost),
      extraction: usd.(c.by_kind["chat"]),
      embeddings: usd.(c.by_kind["embedding"]),
      calls: c.calls
    })
  end

  def expect_questions(args, session) do
    ToolKit.call(session, args, &ExpectQuestions.run/3,
      permission: @p_decide,
      tool: :expect_questions
    )
  end

  def update_gap(args, session) do
    ToolKit.call(session, args, &UpdateGap.run/3, permission: @p_decide, tool: :update_gap)
  end

  def explore(args, session) do
    ToolKit.call(
      session,
      args,
      fn d, actor, cmd ->
        with {:ok, result} <- Explore.run(d, actor, cmd) do
          {:ok, (Map.get(result, :review) || result) |> camel_changes()}
        end
      end,
      permission: @p_explore,
      tool: :explore
    )
  end

  # The instructions a pending change touches are named as the `pointer` tool names its fields: camel case.
  defp camel_changes(%{pointer_revisions: [_ | _] = revisions} = review) do
    camel = fn field ->
      [first | rest] = field |> to_string() |> String.split("_")
      first <> Enum.map_join(rest, &String.capitalize/1)
    end

    %{
      review
      | pointer_revisions:
          Enum.map(revisions, &Map.update!(&1, :changed, fn c -> Enum.map(c, camel) end))
    }
  end

  defp camel_changes(result), do: result

  # The open work about the claims comes only to a key that may read work.
  def search(args, session) do
    ToolKit.call(session, args, &search_for(session, &1, &2, &3),
      permission: @p_read,
      tool: :search
    )
  end

  defp search_for(session, d, actor, cmd) do
    # the notice of entities comes only to a key that may read them: it points at the tool entity
    opts = %{entities: ToolKit.allowed?(session, Entity.read_permission())}

    with {:ok, result} <- Search.run(d, actor, cmd, opts) do
      {:ok,
       if(ToolKit.allowed?(session, @p_work_read),
         do: result,
         else: Map.delete(result, :open_work)
       )}
    end
  end

  def trace(args, session),
    do: ToolKit.call(session, args, &Trace.run/3, permission: @p_read, tool: :trace)

  def neighbours(args, session),
    do: ToolKit.call(session, args, &neighbourhood/3, permission: @p_read, tool: :neighbours)

  # The read of the neighbourhood screen (MG5): `limit` is what it shows on each side.
  defp neighbourhood(d, actor, cmd) do
    d
    |> Neighbourhood.run(actor, %{id: cmd.id, per_side: cmd[:limit]})
    |> teach("limit must be between 1 and 3: claims shown on each side. Leave it out for 3.")
  end

  def paths(args, session),
    do: ToolKit.call(session, args, &find_paths/3, permission: @p_read, tool: :paths)

  # The read of the path screen (MG6).
  defp find_paths(d, actor, cmd) do
    invalid =
      if cmd.from == cmd.to,
        do: "from and to must differ. To see what surrounds one claim, use neighbours.",
        else: "depth must be between 1 and 10: links of a path. Leave it out for 10."

    d
    |> FindPaths.run(actor, %{from: cmd.from, to: cmd.to, depth: cmd[:depth]})
    |> teach(invalid)
  end

  # What the read refuses, said in the terms of the tool (ADR-049). A claim the caller cannot see
  # gets the same words as one that does not exist.
  defp teach({:error, %DomainError{code: :not_found, message: message} = error}, _invalid),
    do:
      {:error,
       %{
         error
         | message:
             message <>
               ". Find claim ids with search or list_claims; an external node such as " <>
               "project:… is not a claim (see it with trace)."
       }}

  defp teach({:error, %DomainError{code: :invalid_input} = error}, invalid),
    do: {:error, %{error | message: invalid}}

  defp teach(result, _invalid), do: result

  def history(args, session) do
    if args["includeQueries"] == true and not ToolKit.allowed?(session, @p_audit) do
      ToolKit.forbidden(session, @p_audit)
    else
      history_call(session, args)
    end
  end

  defp history_call(session, args) do
    # the history of a handoff is read with the permission of the handoffs, not only of the claims
    handoffs? = ToolKit.allowed?(session, @p_handoffs)

    ToolKit.call(
      session,
      args,
      fn d, actor, cmd ->
        with {:ok, result} <- History.run(d, actor, cmd, %{handoffs: handoffs?}),
             do: {:ok, history_result(result)}
      end,
      permission: @p_read,
      dates: [:at, :from, :until],
      tool: :history
    )
  end

  def catch_up(args, session),
    do:
      ToolKit.call(session, args, &CatchUp.run/3,
        permission: @p_read,
        dates: [:since],
        tool: :catch_up
      )

  # The content of a stored file is only there for text (EV14); the vectors of the query log stay inside.
  defp history_result(result) do
    result
    |> Map.update(:source, nil, &source_text/1)
    |> Map.update(:queries, nil, fn queries ->
      Enum.map(queries, &Map.drop(&1, [:vector, :vector_model]))
    end)
    |> Map.reject(fn {_k, v} -> is_nil(v) end)
  end

  defp source_text(nil), do: nil

  defp source_text(%{content: content} = source) when is_binary(content),
    do: source |> Map.delete(:content) |> Map.put(:text, content)

  defp source_text(source), do: source

  def propose(args, session), do: write(session, args, @p_propose, &Propose.run/3, :propose)

  def move_claim(args, session),
    do: write(session, args, @p_propose, &MoveClaim.run/3, :move_claim)

  def ingest(args, session) do
    cond do
      is_binary(args["documentId"]) and not ToolKit.allowed?(session, @p_documents) ->
        ToolKit.forbidden(session, @p_documents)

      not is_binary(args["documentId"]) and not is_binary(get_in(args, ["source", "location"])) ->
        ToolKit.failed(
          session,
          "invalid_input",
          "ingest needs source.location or documentId: send where the document comes from, " <>
            ~s(e.g. source: {"location": "drive://acta.md"}, or the id of one kept with custody.)
        )

      true ->
        ingest_call(args, session)
    end
  end

  defp ingest_call(args, session) do
    write(
      session,
      args,
      @p_ingest,
      fn d, actor, cmd ->
        pre_extracted? = cmd[:mode] == :pre_extracted

        extracts? =
          not pre_extracted? and cmd[:extract] != false and cmd[:document_state] != :draft

        cond do
          not pre_extracted? and is_nil(cmd[:document_id]) and is_nil(cmd[:source][:file]) ->
            {:error,
             DomainError.new(
               :file_required,
               "Send the file: this server does not fetch documents"
             )}

          extracts? and d.llm == NoLlm ->
            {:error,
             DomainError.new(
               :llm_unavailable,
               ~s(No language model is configured: use mode "pre_extracted")
             )}

          true ->
            Ingest.run(d, actor, cmd)
        end
      end,
      :ingest
    )
  end

  # An external node that is an entity is hung on it only for a key that may write entities.
  def link(args, session) do
    opts = %{entities: ToolKit.allowed?(session, Entity.write_permission())}
    write(session, args, @p_link, &Link.run(&1, &2, &3, opts), :link)
  end

  def dispute(args, session), do: write(session, args, @p_dispute, &Dispute.run/3, :dispute)
  def report_gap(args, session), do: write(session, args, @p_gap, &ReportGap.run/3, :report_gap)

  def subscribe(args, session) do
    write(
      session,
      args,
      @p_subscribe,
      fn d, actor, cmd ->
        with {:ok, result} <- Subscribe.run(d, actor, cmd), do: {:ok, with_events(result, cmd)}
      end,
      :subscribe
    )
  end

  # MCP events (MC7): what to follow to receive what this subscription notifies, if the client
  # speaks the Events extension. A question is not an event source: it notifies by digest only.
  defp with_events(%{subscription_id: _} = result, %{target: target} = cmd) do
    arguments = Map.take(target, [:claim, :area])
    kinds = Map.get(cmd, :events) || [:change, :expiry, :dispute, :suspicion]

    if arguments == %{},
      do: result,
      else:
        Map.put(
          result,
          :events,
          for(kind <- kinds, do: %{name: "knowledge.#{kind}", arguments: arguments})
        )
  end

  defp with_events(result, _cmd), do: result

  def list_subscriptions(args, session) do
    ToolKit.call(session, args, &ListSubscriptions.run/3,
      permission: @p_subscribe,
      tool: :list_subscriptions
    )
  end

  def decide(args, session) do
    write(
      session,
      args,
      @p_decide,
      &decide_for/3,
      :decide
    )
  end

  # `dropLinks` removes the suggested links the reviewer does not want, then approves (IN16). Dropping them
  # writes, so a simulation takes none (DE20).
  defp decide_for(_d, _actor, %{dry_run: true, drop_links: [_ | _]}) do
    {:error,
     DomainError.new(
       :invalid_input,
       "dryRun does not take dropLinks: it would drop the links for good. Decide with them, or simulate without"
     )}
  end

  defp decide_for(d, actor, cmd) do
    {drops, cmd} = Map.pop(cmd, :drop_links, [])

    with :ok <- drop_links(d, actor, cmd, drops),
         {:ok, result} <- Decide.run(d, actor, cmd),
         do: {:ok, hide_internal(result)}
  end

  defp drop_links(_d, _actor, _cmd, []), do: :ok

  defp drop_links(d, actor, %{action: :approve, ids: [id]} = cmd, drops) do
    Enum.reduce_while(drops, :ok, fn to, :ok ->
      drop = %{request_id: "#{cmd.request_id}:drop:#{to}", id: id, to: to}

      case DropLink.run(d, actor, drop) do
        {:ok, _} -> {:cont, :ok}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  defp drop_links(_d, _actor, _cmd, _drops) do
    {:error,
     DomainError.new(
       :invalid_input,
       "dropLinks needs action approve and a single id: the proposal whose links you drop"
     )}
  end

  # An item that failed for a reason of the server keeps its details in the log.
  defp hide_internal(%{results: results} = decided) do
    results =
      Enum.map(results, fn
        %{error: %{code: :internal_error} = error} = item ->
          Logger.error("decide #{item.id}: #{error.message}")

          %{
            item
            | error: %{code: :internal_error, message: "The server could not complete this item"}
          }

        item ->
          item
      end)

    %{decided | results: results}
  end

  # Network administration (ADR-035). The membership `admin` flag is checked by every use case; the
  # capability of the key is the ceiling. Retiring an area and removing a member need the id typed again,
  # the same guard the screens ask for.
  def member(args, session), do: Member.call(args, session)
  def agent_key(args, session), do: AgentKey.call(args, session)
  def admin_log(args, session), do: AdminLog.call(args, session)

  def manage_areas(args, session) do
    ToolKit.admin_call(
      session,
      args,
      @p_area_manage,
      fn actor, network, cmd -> area_action(session, actor, network, cmd) end,
      tool: :manage_areas
    )
  end

  defp area_action(session, actor, network, cmd) do
    case cmd[:action] do
      :list -> list_admin_areas(actor, network)
      :create -> active(session, fn -> capped(cmd, &create_area(actor, network, &1)) end)
      :update -> active(session, fn -> capped(cmd, &update_area(session, actor, network, &1)) end)
      :retire -> active(session, fn -> retire_area(actor, network, cmd) end)
      _ -> {:error, {:invalid, __MODULE__, :action}}
    end
  end

  # CU10, ADR-091: no area may be set above the maximum of the installation. A limit already stored
  # stays and counts as the maximum, so this looks only at what the call sets.
  defp capped(%{policy: %{"custody" => %{"maxBytes" => bytes}}} = cmd, fun)
       when is_integer(bytes) do
    max = CustodyLimits.max_bytes()

    if bytes > max,
      do:
        {:error,
         {:invalid_areas,
          [
            "custody maxBytes must be at most #{max}, the maximum of this installation " <>
              "(TEJENTE_CUSTODY_MAX_MB)"
          ]}},
      else: fun.(cmd)
  end

  defp capped(cmd, fun), do: fun.(cmd)

  defp active(%{assigns: %{network_status: :active}}, fun), do: fun.()

  defp active(session, _fun),
    do: {:error, {:network_suspended, session.assigns.network}}

  # The tree as the admin edits it, plus the roles an owner or steward can be (ADR-042).
  defp list_admin_areas(actor, network) do
    input = %{actor: actor, network: network}

    with {:ok, listing} <- AdminAreas.run(input),
         {:ok, used} <- RolesInUse.run(input),
         {:ok, members} <- ListMembers.run(input) do
      {:ok, Map.put(listing, :roles, roles(used, members))}
    end
  end

  # Every role the areas name or a member holds; `holders` 0 means nobody answers for it.
  defp roles(used, members) do
    holders = members |> Enum.flat_map(& &1.roles) |> Enum.frequencies()
    used = Map.new(used, &{&1.role, &1})

    for role <- Enum.sort(Enum.uniq(Map.keys(used) ++ Map.keys(holders))) do
      used
      |> Map.get(role, %{role: role, owned: 0, stewarded: 0, delegated: 0})
      |> Map.put(:holders, Map.get(holders, role, 0))
    end
  end

  defp create_area(actor, network, cmd) do
    with {:ok, id} <- area_id(cmd, :id),
         {:ok, owner} <- required(cmd, :owner) do
      area =
        %{"id" => id, "owner" => owner}
        |> put_present("parent", cmd[:parent])
        |> put_present("steward", cmd[:steward])
        |> put_present("description", blank_to_nil(cmd[:description]))
        |> put_present("policy", cmd[:policy])

      input =
        %{actor: actor, network: network, area: area}
        |> put_present(:version, cmd[:version])

      with {:ok, result} <- CreateArea.run(input) do
        {:ok, %{area: find_area(result.areas, id), version: result.version}}
      end
    end
  end

  @area_changes ~w(owner steward description policy)a

  # DS1 (ADR-068): the visibility of an area is set by its owner or by the admin of the network, and it
  # travels alone: one intention per call, so nothing is half written when the other half is refused.
  defp update_area(_session, actor, network, cmd) do
    if Map.has_key?(cmd, :visibility) do
      case Enum.filter(@area_changes, &Map.has_key?(cmd, &1)) do
        [] -> update_visibility(actor, network, cmd)
        others -> {:error, {:visibility_alone, others}}
      end
    else
      update_area_fields(actor, network, cmd)
    end
  end

  defp update_visibility(actor, network, cmd) do
    with {:ok, id} <- area_id(cmd, :area_id) do
      input =
        Map.merge(
          %{actor: actor, network: network, area_id: id, visibility: cmd[:visibility]},
          Map.take(cmd, [:reason])
        )

      UpdateAreaVisibility.run(input)
    end
  end

  defp update_area_fields(actor, network, cmd) do
    with {:ok, id} <- area_id(cmd, :area_id),
         {:ok, current} <- AdminAreas.run(%{actor: actor, network: network}) do
      case find_area(current.areas, id) do
        nil ->
          {:error, {:not_found, :area, id}}

        area ->
          save_area_update(actor, network, cmd, id, current, area)
      end
    end
  end

  defp save_area_update(actor, network, cmd, id, current, area) do
    input = %{
      actor: actor,
      network: network,
      area_id: id,
      changes: area_changes(cmd, area),
      version: cmd[:version] || current.version
    }

    with {:ok, result} <- UpdateArea.run(input) do
      {:ok, %{area: find_area(result.areas, id), version: result.version}}
    end
  end

  defp area_changes(cmd, area) do
    %{}
    |> then(fn c ->
      if Map.has_key?(cmd, :owner), do: Map.put(c, "owner", cmd[:owner]), else: c
    end)
    |> then(fn c ->
      if Map.has_key?(cmd, :steward),
        do: Map.put(c, "steward", blank_to_nil(cmd[:steward])),
        else: c
    end)
    |> then(fn c ->
      if Map.has_key?(cmd, :description),
        do: Map.put(c, "description", blank_to_nil(cmd[:description])),
        else: c
    end)
    |> then(fn c ->
      if Map.has_key?(cmd, :policy),
        do: Map.put(c, "policy", merge_policy(area["policy"] || %{}, cmd[:policy])),
        else: c
    end)
  end

  defp retire_area(actor, network, cmd) do
    with {:ok, id} <- area_id(cmd, :area_id),
         :ok <- confirmed(Map.put(cmd, :area_id, id), :area_id),
         {:ok, result} <-
           RequestAreaRetirement.run(%{actor: actor, network: network, area_id: id}) do
      {:ok, %{areaId: result.area_id, status: result.status}}
    end
  end

  # `create` takes the area as `id` and `update` and `retire` as `areaId`; both names work in all
  # three. Two that disagree are refused rather than guessed; `field` is the one the error names.
  defp area_id(cmd, field) do
    case Enum.uniq(for value <- [cmd[:id], cmd[:area_id]], value not in [nil, ""], do: value) do
      [id] -> {:ok, id}
      _ -> {:error, {:invalid, __MODULE__, field}}
    end
  end

  defp required(cmd, key) do
    case cmd[key] do
      value when is_binary(value) and value != "" -> {:ok, value}
      _ -> {:error, {:invalid, __MODULE__, key}}
    end
  end

  defp confirmed(cmd, key) do
    if cmd[:confirm] == cmd[key],
      do: :ok,
      else: {:error, {:confirmation_required, cmd[key]}}
  end

  defp put_present(map, _key, nil), do: map
  defp put_present(map, key, value), do: Map.put(map, key, value)

  defp blank_to_nil(value) when is_binary(value),
    do: if(String.trim(value) == "", do: nil, else: value)

  defp blank_to_nil(value), do: value

  # `policy` is merged over the current one, as the areas screen does: send only what changes; a null
  # removes the key. Keys are the JSON ones (`defaultVisibility`, `forbiddenData`…).
  defp merge_policy(current, patch) when is_map(patch) do
    Enum.reduce(patch, current, fn
      {key, nil}, acc -> Map.delete(acc, key)
      {key, value}, acc -> Map.put(acc, key, value)
    end)
  end

  defp find_area(areas, id), do: Enum.find(areas, &(&1["id"] == id))

  defp write(session, args, permission, run, tool),
    do: ToolKit.call(session, args, run, write: true, permission: permission, tool: tool)
end
