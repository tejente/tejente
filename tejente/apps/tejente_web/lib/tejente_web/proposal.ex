defmodule TejenteWeb.Proposal do
  @moduledoc """
  Proposing from a screen (WB11), shared by Aportar and the map so the two ways to propose cannot
  drift: a dry run first (violations, possible duplicate), then the real proposal, and the warning
  about what the network already knows. Each screen keeps its own `request_id` (the core remembers
  a rejected request) and says the outcome in its own words.
  """
  use Phoenix.Component
  use Gettext, backend: TejenteWeb.Gettext

  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.Search.Application.GetClaim
  alias Tejente.Knowledge.Shared.Application.Context
  alias TejenteWeb.{Cajetin, Net}

  @type outcome ::
          {:published, String.t()}
          | {:queued, String.t()}
          | {:rejected, [map()]}
          | {:duplicate, map()}
          | {:error, String.t()}

  @doc """
  The command of what the member wrote (`"area"`, `"text"`, `"location"` and optionally
  `"valid_until"`, a date); with `about`, a change of that claim.
  """
  @spec command(map(), String.t(), map() | nil) :: map()
  def command(draft, request_id, about) do
    Context.compact(%{
      request_id: request_id,
      type: if(about, do: :change, else: :new),
      about: about && about.id,
      area: draft["area"],
      text: draft["text"],
      source: %{location: draft["location"], excerpt: draft["text"]},
      valid_until: end_of_day(draft["valid_until"])
    })
  end

  # a claim that expires on a date is good until that day is over
  defp end_of_day(date) do
    case Date.from_iso8601(date || "") do
      {:ok, date} -> DateTime.new!(date, ~T[23:59:59], "Etc/UTC")
      {:error, _} -> nil
    end
  end

  @doc """
  A dry run and, when nothing is wrong and nothing looks the same, the proposal itself. `opts`
  are the options of `Propose`: the map passes `pending_links` for a claim that relies on another.
  """
  @spec submit(Phoenix.LiveView.Socket.t(), map(), map()) :: outcome()
  def submit(socket, command, opts \\ %{}) do
    case run(socket, Map.put(command, :dry_run, true), opts) do
      {:ok, %{status: :dry_run_ok, possible_duplicate: %{id: id, score: score}}} ->
        {:duplicate, Map.put(claim(socket, id), :score, score)}

      {:ok, %{status: :dry_run_ok}} ->
        send_now(socket, command, opts)

      other ->
        outcome(other)
    end
  end

  @doc "The proposal without a dry run: what the member decided to send anyway."
  @spec send_now(Phoenix.LiveView.Socket.t(), map(), map()) :: outcome()
  def send_now(socket, command, opts \\ %{}), do: socket |> run(command, opts) |> outcome()

  defp run(socket, command, opts),
    do: Net.run(socket, :claim_propose, &Propose.run(&1, &2, &3, opts), command)

  defp outcome({:ok, %{status: :published, claim_id: id}}), do: {:published, id}
  defp outcome({:ok, %{status: :queued, claim_id: id}}), do: {:queued, id}
  defp outcome({:ok, %{status: :rejected, violations: violations}}), do: {:rejected, violations}
  defp outcome({:error, error}), do: {:error, Net.message(error)}

  defp claim(socket, id) do
    case Net.run(socket, :claim_read, &GetClaim.run/3, %{id: id}) do
      {:ok, claim} -> claim
      _ -> %{id: id, text: id}
    end
  end

  attr :claim, :map, required: true
  slot :inner_block, required: true, doc: "what the member can do instead"

  @doc "The warning that the network already knows something like this."
  def duplicate_warning(assigns) do
    ~H"""
    <section
      id="duplicate"
      class="cj-card cj-pad"
      style="display: flex; flex-direction: column; gap: 12px"
    >
      <Cajetin.notice kind={:warn}>
        ! {gettext("It looks like the network already knows this:")}
      </Cajetin.notice>
      <p>{@claim.text}</p>
      <div style="display: flex; flex-wrap: wrap; gap: 16px; align-items: center">
        {render_slot(@inner_block)}
      </div>
    </section>
    """
  end
end
