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

  # every refusal there is, by the code of the use case: the words are of here, never of the use case
  @refusals %{
    invalid_code: {401, "invalid_code", "This code is not valid."},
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
    forbidden_data: {422, "forbidden_data", "The text holds data that is not kept here."},
    invalid_input:
      {422, "invalid_input",
       "A field is not valid: text and note take 2000 characters, reason 1000 and id 100; branch is " <>
         "yes or no, and goes only where the notice says."}
  }
  @other {409, "refused", "This cannot be done."}

  @doc "What the endpoint says for an error of the use case: status, error and message."
  @spec refusal(atom()) :: {pos_integer(), String.t(), String.t()}
  def refusal(code), do: Map.get(@refusals, code, @other)

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%{method: "PUT", path_info: ["external", "phase", action]} = conn, _opts)
      when is_map_key(@actions, action),
      do: conn |> handle(@actions[action]) |> halt()

  def call(conn, _opts), do: conn

  defp handle(conn, action) do
    # the address as a fixed size: a header says whatever a client writes in it
    address = {:external_wrong, :crypto.hash(:sha256, ClientIp.of(conn))}

    if RateWindow.read(address) >= @wrong_by_ip do
      too_many(conn)
    else
      {body, conn} = body(conn)
      code = code(conn)

      case verified(code) do
        {:ok, deps, key} -> counted(conn, deps, key, action, code, body, address)
        :error -> wrong(conn, address)
      end
    end
  end

  defp code(conn) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> code] -> code
      _ -> nil
    end
  end

  # the deps of the network the code names, and what its requests are counted by
  defp verified(code) do
    with {:ok, network, _delivery, _mac} <- PhaseCode.parse(code),
         {:ok, config, _status} <- Composition.load_config(network),
         deps = Composition.deps(network, config, caller: %{actor: "system"}),
         {:ok, {delivery, generation}} <- Answer.identify(deps, code) do
      {:ok, deps, {:external_code, network, delivery, generation}}
    else
      _ -> :error
    end
  end

  # counted and checked in one step, so that those sent at once are counted one by one
  defp wrong(conn, address) do
    if RateWindow.count(address) > @wrong_by_ip,
      do: too_many(conn),
      else: refuse(conn, :invalid_code)
  end

  defp counted(conn, deps, key, action, code, body, address) do
    cond do
      RateWindow.count(key) > @by_code ->
        too_many(conn)

      body == {:error, :too_large} ->
        refuse(conn, 413, "too_large", "The body is larger than #{@max_body} bytes.")

      body == {:error, :invalid_json} ->
        refuse(conn, 400, "invalid_json", "The body is a JSON object.")

      true ->
        {:ok, cmd} = body

        case Answer.run(deps, action, code, cmd) do
          {:ok, result} -> send_json(conn, 200, %{work: result.work, case: result.case})
          # ended since it was looked at
          {:error, %{code: :invalid_code}} -> wrong(conn, address)
          {:error, %{code: error}} -> refuse(conn, error)
        end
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

  defp too_many(conn),
    do:
      conn
      |> put_resp_header("retry-after", "60")
      |> refuse(429, "too_many_requests", "Try again in a minute.")

  defp refuse(conn, code) do
    {status, error, message} = refusal(code)
    refuse(conn, status, error, message)
  end

  defp refuse(conn, status, error, message),
    do: send_json(conn, status, %{error: error, message: message})

  defp send_json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("cache-control", "no-store")
    |> send_resp(status, JSON.encode!(body))
  end
end
