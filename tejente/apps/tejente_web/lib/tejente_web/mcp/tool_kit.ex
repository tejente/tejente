defmodule TejenteWeb.Mcp.ToolKit do
  @moduledoc """
  What every MCP tool does around its use case:

  * closed input: an unknown argument is `-32602`, never ignored (MC2); the actor is never an input;
  * JSON in → the use case's atoms and snake case (`requestId` → `request_id`, `"new"` → `:new`,
    ISO 8601 → `DateTime`), for the keys the core knows;
  * the use case runs as the member of the network (`session.assigns.member`);
  * a write's `requestId` is prefixed with the actor, so nobody reads another's stored result by
    reusing an id, and a `duplicate_request` is retried once to return the winner's result;
  * the result goes out as camel case JSON; a business error is a tool error
    `{error: {code, message}}` the model can read; anything else is logged and hidden.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Shared.Authorization
  alias TejenteWeb.CustodyLimits
  alias TejenteWeb.Mcp.{AdminErrors, Help, Hints, Input}

  require Logger
  alias Tejente.Shared.Actor

  # Every key a tool input may carry: also the atoms we may create (never from user text).
  @keys ~w(to against suggested_area request_id type area text source location mode excerpt official file media_type
           content claim_type about pointer system locator scope country language context tags
           valid_until visibility resolves_gap dry_run root depth include_policy question areas
           states include_historical limit id direction types at from until include_queries
           open_source context target claim tag query events cancel ids except action reason
           close_reason merge_into extract document_state effective_date link_to claims
           excerpt_fingerprint policy owner steward parent version confirm kind actor_id email
           roles admin invitation_id role_id area_id cursor keywords description name
           show_member_emails email_document_notices title document_id share_with unshare share_until
           retain_until shared_with_me since size sha256 agent claim_id gap_id handoff_id supersedes done expires_in_days
           pending_only list include_evidence questions work_id claim acceptance priority due_at assignees links assign unassign add_links remove_links state outcome due_before link author
           drop_links assignee clear_due tool client minutes notes level audience people channel trial
           deadline compatibility agents requires has archived
           aliases external_id responsible webhook_url trusted person_kind member_id document_kind type_name alias op into
           mcp destination params skill procedure access_note contact use_note template matrix set
           unset change summary revoke_agents event lease_minutes phases closes work_title work_description
           next branches answer expected_time blocked_exit requires_approval agent_of person role branch on_overdue blocked_handoff
           house_rules declined phase)a
  @atom_values ~w(type mode direction action close_reason claim_type document_state kind list priority state outcome level channel person_kind document_kind)a
  @atom_list_values ~w(states types events)a
  @default_dates ~w(valid_until at until effective_date due_at due_before)a
  @by_name Map.new(@keys, &{Atom.to_string(&1), &1})
  # camelCase of the keys, both ways
  @camel Map.new(@keys, fn k ->
           {k,
            k
            |> Atom.to_string()
            |> Macro.camelize()
            |> String.replace(~r/^./, &String.downcase/1)}
         end)
  @from_camel Map.new(@camel, fn {k, c} -> {c, k} end)

  @doc "The arguments as the use case takes them, or `{:error, message}` for an unknown argument."
  @spec input(map(), [atom()]) :: {:ok, map()} | {:error, String.t()}
  def input(args, dates \\ @default_dates) when is_map(args) do
    {:ok, convert_in(args, dates)}
  catch
    {:unknown, key} -> {:error, "unknown argument #{key}"}
    {:invalid, key, why} -> {:error, "#{key} #{why}"}
  end

  defp convert_in(%{} = map, dates) do
    Map.new(map, fn {key, value} ->
      atom = Map.get(@from_camel, key) || Map.get(@by_name, key) || throw({:unknown, key})
      {atom, value(atom, value, dates)}
    end)
  end

  defp value(:file, %{} = map, dates), do: map |> convert_in(dates) |> decode_file()

  # what an agent says about itself: its kind is a name it chooses, never one of our enums
  defp value(:agent, %{} = map, _dates) do
    Map.new(map, fn {key, v} ->
      {Map.get(@from_camel, key) || Map.get(@by_name, key) || throw({:unknown, key}), v}
    end)
  end

  defp value(key, %{} = map, dates)
       when key in [
              :source,
              :scope,
              :pointer,
              :target,
              :claim,
              :audience,
              :compatibility,
              :mcp,
              :skill,
              :responsible,
              :blocked_handoff
            ],
       do: convert_in(map, dates)

  defp value(key, list, dates)
       when key in [:claims, :links, :add_links, :remove_links, :phases, :branches] and
              is_list(list),
       do: Enum.map(list, &convert_in(&1, dates))

  defp value(key, v, _dates) when key in @atom_values and is_binary(v), do: atom(key, v)

  defp value(key, list, _dates) when key in @atom_list_values and is_list(list),
    do: Enum.map(list, &atom(key, &1))

  defp value(key, v, dates) when is_binary(v) do
    if key in dates, do: date(key, v), else: v
  end

  defp value(_key, v, _dates), do: v

  @max_file 10 * 1024 * 1024

  # Documents travel in the call, in base64; the server opens no path and no URL (ADR-026).
  defp decode_file(%{content: encoded} = file) do
    case Base.decode64(encoded) do
      {:ok, ""} ->
        throw({:invalid, "file", "is empty"})

      {:ok, content} when byte_size(content) > @max_file ->
        throw(
          {:invalid, "file",
           "is too large: a file sent in the call, in base64, is at most #{@max_file} bytes. " <>
             "Send a larger one by upload link: #{CustodyLimits.by_link()}"}
        )

      {:ok, content} ->
        %{file | content: content}

      :error ->
        throw({:invalid, "file", "content must be base64"})
    end
  end

  defp decode_file(_file), do: throw({:invalid, "file", "needs content, name and mediaType"})

  # The values of every enum of the schemas (checked against `enum` before this).
  @values Map.new(
            ~w(new change note translation pointer reference hybrid fact rule decision definition
               procedure up down both depends_on uses applies translates approve reject renew
               archive merge close_gap not_applicable live_data not_covered duplicate doubtful contradiction once
               pre_extracted approved draft answerable likely_gaps popular for_me to_review
               proposals disputes gaps predicted access read propose pending cancelled
               expiry dispute suspicion active suspect disputed expired historical person agent
               list create update retire invite remove revoke resend_invitation revoke_invitation get assign unassign effective preview
               archived settings deposit get share send inbox reply ack open low normal high urgent in_progress blocked done
               rejected obsolete claim document gap work publish skill_versions optional recommended required
               install report stable beta generic system external member custody proposed retired ok broken
              handoff expiring reset_password key connection workflow skill_update case),
            &{&1, String.to_atom(&1)}
          )

  defp atom(key, v) do
    case Map.fetch(@values, v) do
      {:ok, atom} -> atom
      :error -> throw({:invalid, Map.fetch!(@camel, key), "has an unknown value"})
    end
  end

  defp date(key, v) do
    case DateTime.from_iso8601(v) do
      {:ok, at, _} ->
        at

      _ ->
        throw(
          {:invalid, Map.fetch!(@camel, key),
           "must be an ISO 8601 date-time such as 2027-03-31T00:00:00Z"}
        )
    end
  end

  @doc "A use case result as camel case JSON."
  @spec output(term()) :: term()
  def output(nil), do: nil
  def output(v) when is_boolean(v) or is_number(v) or is_binary(v), do: v
  def output(v) when is_atom(v), do: Atom.to_string(v)
  def output(%DateTime{} = v), do: DateTime.to_iso8601(v)
  def output(%Date{} = v), do: Date.to_iso8601(v)
  def output(%{__struct__: _} = v), do: v |> Map.from_struct() |> output()
  def output(%{} = map), do: Map.new(map, fn {k, v} -> {key(k), output(v)} end)
  def output(list) when is_list(list), do: Enum.map(list, &output/1)
  def output(tuple) when is_tuple(tuple), do: tuple |> Tuple.to_list() |> output()

  defp key(k) when is_atom(k), do: Map.get_lazy(@camel, k, fn -> camel(Atom.to_string(k)) end)
  defp key(k), do: to_string(k)

  defp camel(name) do
    [first | rest] = String.split(name, "_")
    first <> Enum.map_join(rest, &String.capitalize/1)
  end

  @doc """
  Runs `fun.(deps, actor_id, cmd)` for the tool call. `opts`:

  * `tool: :decide` checks the arguments against that tool's schema first (ADR-049), so the answer
    names the field, says what was expected and suggests the way out;
  * `input: args` checks those arguments instead of the ones converted (a tool that dispatches on
    `action` validates the whole call and converts it without the `action`);
  * `write: true` scopes the `requestId`;
  * `reply: fun` builds the content of a successful answer instead of the camel case JSON;
  * `permission: "<ctx>.<aggregate>.<verb>"` refuses the call unless the API key
    carries it (ADR-034). `whoami` passes none.

  A refused call and a bad input are tool errors the model can read, never a domain error.
  """
  @spec call(Phantom.Session.t(), map(), (term(), String.t(), map() -> term()), keyword()) ::
          tuple()
  def call(session, args, fun, opts \\ []) do
    case Keyword.get(opts, :permission) do
      nil ->
        do_call(session, args, fun, opts)

      permission ->
        if allowed?(session, permission),
          do: do_call(session, args, fun, opts),
          else: forbidden(session, permission)
    end
  end

  defp do_call(session, args, fun, opts) do
    with :ok <- check(args, opts),
         {:ok, cmd} <- input(args, Keyword.get(opts, :dates, @default_dates)) do
      %{deps: d, member: %{id: actor}} = session.assigns
      answer(session, run(fun, d, actor, cmd, opts), opts[:reply])
    else
      {:error, message} -> failed(session, "invalid_input", message)
    end
  end

  # The input of a tool, against its own schema: which fields it has, which are needed and which
  # values are allowed. Without a `tool`, the closed input of `input/2` is all there is.
  defp check(args, opts) do
    case Keyword.get(opts, :tool) do
      nil -> :ok
      tool -> Input.check(tool, Keyword.get(opts, :input, args))
    end
  end

  @doc "Whether the key behind this session holds `permission`."
  @spec allowed?(Phantom.Session.t(), String.t()) :: boolean()
  def allowed?(%{assigns: %{actor: actor}}, permission),
    do: Authorization.allowed?(actor, permission)

  @doc """
  Runs an admin use case of the `networks` context (ADR-035): `fun.(actor, network, cmd)` with the same
  closed input. The key's capability is the ceiling; the use case reads the membership `admin` flag.
  Its errors are atoms and tuples, named by `AdminErrors` instead of hidden as internal ones.
  """
  @spec admin_call(
          Phantom.Session.t(),
          map(),
          String.t(),
          (Actor.t(), String.t(), map() -> term()),
          keyword()
        ) :: tuple()
  def admin_call(session, args, permission, fun, opts \\ []) do
    if allowed?(session, permission) do
      admin_input(session, args, fun, opts)
    else
      audit_refused(session, args)
      forbidden(session, permission)
    end
  end

  defp admin_input(session, args, fun, opts) do
    with :ok <- check(args, opts),
         {:ok, cmd} <- input(args) do
      %{actor: actor, network: network} = session.assigns
      result = admin_run(fun, actor, network, cmd)
      audit(session, cmd, result)
      admin_reply(session, result)
    else
      {:error, message} -> failed(session, "invalid_input", message)
    end
  end

  # Every admin call, accepted or not, leaves a line with the key, the person behind it, the action and
  # the network; never a token and never the arguments (ADR-035).
  defp audit(session, cmd, result) do
    a = session.assigns
    outcome = if match?({:ok, _}, result) or result == :ok, do: "ok", else: error_code(result)

    Logger.info(
      "MCP admin: key=#{a.actor.id} principal=#{Actor.principal_id(a.actor)} " <>
        "network=#{a.network} action=#{cmd[:action]} result=#{outcome}"
    )
  end

  defp audit_refused(session, args) do
    a = session.assigns

    Logger.info(
      "MCP admin refused: key=#{a.actor.id} principal=#{Actor.principal_id(a.actor)} " <>
        "network=#{a.network} action=#{Map.get(args, "action")}"
    )
  end

  defp error_code({:error, error}), do: error |> AdminErrors.render() |> elem(0)
  defp error_code(_other), do: "error"

  defp admin_run(fun, actor, network, cmd) do
    fun.(actor, network, cmd)
  rescue
    e ->
      Logger.error("MCP admin tool failed: " <> Exception.format(:error, e, __STACKTRACE__))
      {:error, :internal}
  end

  defp admin_reply(session, {:ok, result}),
    do: {:reply, Phantom.Tool.structured(output(result)), session}

  defp admin_reply(session, :ok),
    do: {:reply, Phantom.Tool.structured(%{ok: true}), session}

  defp admin_reply(session, {:error, error}) do
    {code, message} = AdminErrors.render(error)
    {:reply, failure(code, message), session}
  end

  defp admin_reply(session, _other),
    do: {:reply, failure("internal_error", "The server could not complete the request"), session}

  @doc """
  A tool error for the fields one action of a tool needs and did not get (ADR-049): a tool that
  dispatches on `action` knows which ones only after reading it.
  """
  @spec missing(Phantom.Session.t(), atom(), String.t(), [String.t()]) :: tuple()
  def missing(session, tool, action, fields) do
    message =
      Enum.map_join(fields, " ", fn field ->
        case Hints.missing(tool, field) do
          nil -> "#{action} needs #{field}."
          hint -> "#{action} needs #{field}: #{hint}."
        end
      end)

    failed(session, "invalid_input", message)
  end

  @doc "A tool error with a code the model can read."
  @spec failed(Phantom.Session.t(), String.t(), String.t()) :: tuple()
  def failed(session, "invalid_input" = code, message),
    do: {:reply, failure(code, Help.teach(session, message)), session}

  def failed(session, code, message), do: {:reply, failure(code, message), session}

  @doc "A write refused because the network is suspended (ADR-031)."
  @spec suspended(Phantom.Session.t()) :: tuple()
  def suspended(session),
    do: failed(session, "network_suspended", "The network is suspended: reads only.")

  @doc "A tool error for a key without `permission` (ADR-034)."
  @spec forbidden(Phantom.Session.t(), String.t()) :: tuple()
  def forbidden(session, permission) do
    Logger.info("MCP tool refused: key #{session.assigns.actor.id} lacks #{permission}")

    {:reply, failure("forbidden", "This API key does not hold the permission #{permission}"),
     session}
  end

  defp run(fun, d, actor, cmd, opts) do
    write? = Keyword.get(opts, :write, false)
    cmd = if write?, do: Map.update!(cmd, :request_id, &"#{actor}:#{&1}"), else: cmd

    case fun.(d, actor, cmd) do
      {:error, %DomainError{code: :duplicate_request}} when write? -> fun.(d, actor, cmd)
      other -> other
    end
  rescue
    e ->
      Logger.error("MCP tool failed: " <> Exception.format(:error, e, __STACKTRACE__))
      {:error, :internal}
  end

  defp answer(session, {:ok, result}, build) when is_function(build),
    do: {:reply, build.(result), session}

  defp answer(session, result, _build), do: reply(session, result)

  defp reply(session, {:ok, result}),
    do: {:reply, Phantom.Tool.structured(output(result)), session}

  defp reply(session, {:error, %DomainError{code: :invalid_input, message: message}}),
    do: failed(session, "invalid_input", message)

  # A deleted entity answers `gone` with its tombstone: the record that says it existed, with no data of it.
  defp reply(
         session,
         {:error, %DomainError{code: :gone, message: message, details: %{tombstone: tombstone}}}
       ) do
    body = %{error: %{code: "gone", message: message, tombstone: output(tombstone)}}
    {:reply, Phantom.Tool.error(JSON.encode!(body)), session}
  end

  defp reply(session, {:error, %DomainError{code: code, message: message}}),
    do: {:reply, failure(to_string(code), message), session}

  defp reply(session, _internal),
    do: {:reply, failure("internal_error", "The server could not complete the request"), session}

  defp failure(code, message) do
    Phantom.Tool.error(JSON.encode!(%{error: %{code: code, message: message}}))
  end
end
