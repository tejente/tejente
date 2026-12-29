defmodule TejenteWeb.ExternalPhasePlug do
  @moduledoc """
  `PUT /external/phase/{note,close,block}` (ADR-143): what an external system does with the phase it was told
  of. The code of the notice goes in `Authorization: Bearer`, never in the address, and is the whole
  authority: no session, account nor key, and the network is the one it names, under row level security.

  It reads the body itself, a JSON object of 64 KB at most, so that nothing of it is parsed into the
  parameters that are logged. A code takes 60 requests a minute; an address that sends 20 wrong codes in a
  minute is answered 429 for the rest of it. Every wrong code is the same 401, whatever it sends. An answer
  says the states of the work and of the case, or what is wrong with what was sent, in words of its own:
  never a name of the case, a phase or an area.
  """
  @behaviour Plug

  import Plug.Conn

  alias Tejente.Knowledge.ExternalSystems.Application.Answer
  alias Tejente.Knowledge.ExternalSystems.Domain.PhaseCode
  alias TejenteWeb.{ClientIp, Composition, RateWindow}

  @actions %{"note" => :note, "close" => :close, "block" => :block}
  @max_body 64 * 1024
  @by_code 60
  @wrong_by_ip 20

  # by error of the use case: the status and what is said
  @said %{
    work_ended: {409, "ended", "This work has ended: there is nothing left to do on it."},
    approval_required:
      {409, "approval_required",
       "This phase needs approval: leave a note and a person closes or moves it."},
    work_waiting: {409, "work_waiting", "This work waits for other works: it cannot start yet."},
    invalid_transition: {409, "conflict", "The work is not in a state that allows this."},
    note_id_used: {409, "note_id_used", "That id was already used by a note with another text."},
    notes_limit: {409, "notes_limit", "This work takes no more notes."},
    network_suspended: {409, "unavailable", "Nothing can be written now."},
    area_retiring: {409, "unavailable", "Nothing can be written now."},
    branch_required:
      {422, "branch_required", "This phase asks a question: send branch yes or no."},
    reason_required: {422, "reason_required", "A reason is required."},
    forbidden_data: {422, "forbidden_data", "The text holds data that is not kept here."}
  }

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%{method: "PUT", path_info: ["external", "phase", action]} = conn, _opts)
      when is_map_key(@actions, action),
      do: conn |> handle(@actions[action]) |> halt()

  def call(conn, _opts), do: conn

  defp handle(conn, action) do
    ip = {:external_wrong, ClientIp.of(conn)}
    code = code(conn)

    cond do
      RateWindow.read(ip) >= @wrong_by_ip ->
        too_many(conn)

      code && RateWindow.count({:external_code, :crypto.hash(:sha256, code)}) > @by_code ->
        too_many(conn)

      true ->
        answer_to(conn, action, code, ip)
    end
  end

  defp code(conn) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> code] -> code
      _ -> nil
    end
  end

  defp answer_to(conn, action, code, ip) do
    {body, conn} = body(conn)

    # a body that cannot be read asks nothing: the code is still checked, so a bad one learns nothing

    cmd =
      case body do
        {:ok, sent} -> sent
        {:error, _} -> %{}
      end

    case {run(action, code, cmd), body} do
      {{:error, %{code: :invalid_code}}, _} ->
        RateWindow.count(ip)
        refuse(conn, 401, "invalid_code", "This code is not valid.")

      {_, {:error, :too_large}} ->
        refuse(conn, 413, "too_large", "The body is larger than #{@max_body} bytes.")

      {_, {:error, :invalid_json}} ->
        refuse(conn, 400, "invalid_json", "The body is a JSON object.")

      {{:ok, result}, _} ->
        send_json(conn, 200, %{work: result.work, case: result.case})

      {{:error, error}, _} ->
        refused(conn, error)
    end
  end

  defp run(action, code, cmd) do
    with {:ok, network, _delivery, _mac} <- PhaseCode.parse(code),
         {:ok, config, _status} <- Composition.load_config(network) do
      deps = Composition.deps(network, config, caller: %{actor: "system"})
      Answer.run(deps, action, code, cmd)
    else
      _ -> {:error, %{code: :invalid_code}}
    end
  end

  defp body(conn) do
    case read_body(conn, length: @max_body, read_length: @max_body) do
      {:ok, raw, conn} -> {decode(raw), conn}
      {:more, _, conn} -> {{:error, :too_large}, conn}
      {:error, _} -> {{:error, :invalid_json}, conn}
    end
  end

  # only these names become keys
  @fields %{
    "text" => :text,
    "id" => :id,
    "reason" => :reason,
    "note" => :note,
    "branch" => :branch
  }

  defp decode(raw) do
    case JSON.decode(raw) do
      {:ok, %{} = sent} ->
        {:ok,
         for({name, key} <- @fields, Map.has_key?(sent, name), into: %{}, do: {key, sent[name]})}

      _ ->
        {:error, :invalid_json}
    end
  end

  defp refused(conn, %{code: :invalid_input, message: message}),
    # its messages are about what was sent: a field and its limit
    do: refuse(conn, 422, "invalid_input", message)

  defp refused(conn, %{code: code}) do
    {status, error, message} =
      Map.get(@said, code, {409, "conflict", "The work is not in a state that allows this."})

    refuse(conn, status, error, message)
  end

  defp too_many(conn),
    do:
      conn
      |> put_resp_header("retry-after", "60")
      |> refuse(429, "too_many_requests", "Try again in a minute.")

  defp refuse(conn, status, error, message),
    do: send_json(conn, status, %{error: error, message: message})

  defp send_json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("cache-control", "no-store")
    |> send_resp(status, JSON.encode!(body))
  end
end
