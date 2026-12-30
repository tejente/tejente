defmodule Tejente.Knowledge.Test.ClaimListWorld do
  @moduledoc """
  The world whose `list_claims` answers are saved (SPRINT-162, PF30): claims of every visibility, state,
  kind and type, in areas that each member reads differently, with and without dates. `answers/1` walks
  every filter, order and cursor for several members and renders pages, totals and cursors, the same text
  for the same code: the attributes of a claim come from a stable hash of its number.
  """
  import Tejente.Knowledge.Test.Fixture, only: [policy: 1]

  alias Tejente.Knowledge.Search.Application.ListClaims
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Test.Contracts.Helpers
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.Env

  @now ~U[2026-12-10 10:00:00.000000Z]
  @day 86_400
  @members ~w(marta pedro ana luis agent:prices eva)

  def members, do: @members
  def now, do: @now

  def areas do
    for {id, owner, visibility, parent} <- [
          {"open", "role:partner", "internal", nil},
          {"pub", "role:site-manager", "public", nil},
          {"restricted", "role:partner", "role:partner", nil},
          {"tech", "role:technical-architect", "role:technical-architect", nil},
          {"sub", "role:partner", "internal", "open"}
        ] do
      %Area{
        id: id,
        parent: parent,
        owner: owner,
        policy: policy(level: :open, default_visibility: visibility)
      }
    end
  end

  def actors, do: Fixture.actors()

  @doc "A member with a cell in `tech` and a `restricted` area that is only a door for who cannot read it."
  def access do
    %{
      role_cells: %{{"role:quality-lead", "tech"} => :read},
      area_visibility: %{"restricted" => :discoverable}
    }
  end

  @doc "Sets the world's access and writes its claims and usage through the stores of `w`."
  def build(w) do
    Env.update(w.env, &put_in(&1, [:networks, w.d.scope.network_id, :access], access()))
    claims = for n <- 1..90, do: claim(n)
    save(w, claims)
    # saved again: keeps its place in the order, with what it says now
    save(w, for(c <- claims, rem(number(c), 17) == 0, do: %{c | version: 2}))

    for n <- 1..12 do
      :ok =
        w.d.usage.record(w.d.scope, %{
          at: DateTime.add(@now, -n * @day, :second),
          actor: "pedro",
          question: "q",
          answered: true,
          result_ids: for(k <- 1..90, rem(k, n + 1) == 0, do: id(k))
        })
    end

    w
  end

  defp save(w, claims),
    do: Helpers.write(%{d: w.d}, fn tx -> Enum.each(claims, &(:ok = w.d.claims.save(tx, &1))) end)

  def id(n), do: "claim_" <> String.pad_leading(Integer.to_string(n), 2, "0")
  defp number(%{id: "claim_" <> n}), do: String.to_integer(n)

  defp pick(n, key, values), do: Enum.at(values, :erlang.phash2({n, key}, length(values)))

  def claim(n) do
    area = pick(n, :area, ~w(open open pub restricted tech sub))
    default = Enum.find(areas(), &(&1.id == area)).policy.default_visibility

    visibility =
      pick(n, :visibility, [
        default,
        default,
        default,
        "public",
        "internal",
        "role:partner",
        "role:site-manager"
      ])

    state =
      pick(n, :state, [
        :active,
        :active,
        :active,
        :active,
        :suspect,
        :disputed,
        :expired,
        :historical,
        :archived,
        :proposed,
        :rejected
      ])

    Helpers.claim(id(n),
      area: area,
      visibility: visibility,
      state: state,
      kind: pick(n, :kind, [:claim, :claim, :claim, :claim, :claim, :claim, :change, :move]),
      type: pick(n, :type, [:fact, :rule, :decision]),
      author: pick(n, :author, ["pedro", "marta", "ana", nil]),
      tags: pick(n, :tags, [[], nil, ["obra"], ["prueba", "obra"], ["Petición"], ["zona b"]]),
      text:
        pick(n, :text, [
          "La petición de prueba",
          "Nota sobre la obra",
          "El año fiscal",
          "El ano",
          "ACÚSTICA de la zona B",
          "zone B facade wool"
        ]) <> " #{rem(n, 30)}",
      source: %{
        location:
          pick(n, :location, ["drive://minutes/a.pdf", "drive://acta-obra.pdf", "erp://clientes"])
      },
      valid_from: valid_from(n),
      valid_until: valid_until(n)
    )
  end

  # several claims share an instant, so that orders have ties
  defp valid_from(n) do
    pick(n, :from, [
      nil,
      ago(400),
      ago(40),
      ago(40),
      ago(1),
      ~U[2026-11-01 08:30:00.123456Z],
      @now
    ])
  end

  defp valid_until(n) do
    pick(n, :until, [
      nil,
      nil,
      ago(10),
      DateTime.add(@now, -500_000, :microsecond),
      @now,
      ahead(10),
      ahead(30),
      DateTime.add(ahead(30), 500_000, :microsecond),
      DateTime.add(ahead(30), 2, :second),
      ahead(60),
      ahead(90),
      ahead(200)
    ])
  end

  defp ago(days), do: DateTime.add(@now, -days * @day, :second)
  defp ahead(days), do: DateTime.add(@now, days * @day, :second)

  # ── the walks ─────────────────────────────────────────────────────────────────────────────

  @doc "The filters walked in the order of writing."
  def filters do
    [
      %{},
      %{states: [:suspect]},
      %{states: [:disputed]},
      %{states: [:expired]},
      %{states: [:historical]},
      %{states: [:archived]},
      %{states: [:active, :suspect, :disputed, :expired, :historical, :archived]},
      %{claim_type: :fact},
      %{claim_type: :rule},
      %{claim_type: :decision},
      %{tag: "obra"},
      %{tag: "Petición"},
      %{tag: "peticion"},
      %{keywords: ["peticion"]},
      %{keywords: ["PRUEBA", "obra"]},
      %{keywords: ["ano"]},
      %{keywords: ["año"]},
      %{keywords: ["acustica", " "]},
      %{keywords: ["acta-obra"]},
      %{keywords: ["acta-obra"], search_source: true},
      %{author: "pedro"},
      %{author: "nobody"},
      %{expiry: :none},
      %{expiry: :expired, states: [:active, :expired]},
      %{expiry: :in_30d},
      %{expiry: :in_90d},
      %{from: ago(40)},
      %{until: ago(40)},
      %{from: ago(40), until: ago(1)},
      %{from: ~U[2026-11-01 08:30:00.123456Z], until: ~U[2026-11-01 08:30:00.123456Z]},
      %{area: "open"},
      %{area: "pub"},
      %{area: "restricted"},
      %{area: "tech"},
      %{area: "sub"},
      %{area: "nope"},
      %{area: "open", claim_type: :rule, author: "marta", tag: "obra"},
      %{area: "pub", keywords: ["obra"], states: [:active, :suspect], expiry: :in_90d}
    ]
  end

  @sorts [:recent, :expiry, :used, :text]
  defp sorted_filters,
    do: [
      %{},
      %{states: [:active, :suspect, :disputed, :expired], with_usage: true},
      %{area: "open", claim_type: :fact},
      %{tag: "obra"},
      %{keywords: ["obra"], search_source: true},
      %{expiry: :in_90d, author: "pedro"},
      %{from: ago(400), until: ago(1)}
    ]

  @doc "Every command walked: each filter as written, and some in each order."
  def commands,
    do:
      filters() ++
        for(sort <- @sorts, filter <- sorted_filters(), do: Map.put(filter, :sort, sort))

  @doc "Every page of `cmd` for `member`: `{ids, total, next_cursor, items}` or `{:error, code}`."
  def walk(w, member, cmd, cursor \\ nil) do
    case page(w, member, cmd, cursor) do
      {_ids, _total, nil, _claims} = last -> [last]
      {:error, _} = error -> [error]
      {_ids, _total, next, _claims} = page -> [page | walk(w, member, cmd, next)]
    end
  end

  defp page(w, member, cmd, cursor) do
    case ListClaims.run(w.d, member, Map.merge(%{limit: 7, cursor: cursor}, cmd)) do
      {:ok, %{claims: claims, total: total, next_cursor: next}} ->
        {Enum.map(claims, & &1.id), total, next, claims}

      {:error, e} ->
        {:error, e.code}
    end
  end

  @doc """
  Asks each cursor written in `saved` for the page after it: `{cursors asked, those whose page is not the
  one written after them}`. The cursors are only those of `saved`, none of this run.
  """
  def resume(w, saved) do
    blocks =
      saved
      |> String.split("\nitems\n")
      |> hd()
      |> String.split("\n", trim: true)
      |> Enum.chunk_while(
        nil,
        fn
          "  " <> _ = page, {head, pages} -> {:cont, {head, [page | pages]}}
          head, nil -> {:cont, {head, []}}
          head, block -> {:cont, block, {head, []}}
        end,
        &{:cont, &1, nil}
      )
      |> Map.new(fn {head, pages} -> {head, Enum.reverse(pages)} end)

    for member <- @members,
        cmd <- commands(),
        [before, after_it] <-
          Enum.chunk_every(Map.fetch!(blocks, "#{member} #{render_cmd(cmd)}"), 2, 1, :discard),
        reduce: {0, []} do
      {asked, wrong} ->
        cursor = before |> String.split("] ") |> List.last() |> String.split(" ") |> hd()
        got = w |> page(member, cmd, cursor) |> render_page() |> String.trim_trailing()

        {asked + 1,
         if(got == String.trim_trailing(after_it), do: wrong, else: [{member, cmd, got} | wrong])}
    end
  end

  def answers(w) do
    walks =
      for member <- @members, cmd <- commands() do
        [member, " ", render_cmd(cmd), "\n" | Enum.map(walk(w, member, cmd), &render_page/1)]
      end

    IO.iodata_to_binary([walks, "\nitems\n", items(w)])
  end

  # a map prints in no promised order
  defp render_cmd(cmd), do: cmd |> Enum.sort() |> inspect()

  defp render_page({:error, code}), do: "  error #{code}\n"

  defp render_page({ids, total, next, claims}) do
    used = for %{answered: n} <- claims, do: n
    used = if used == [], do: "", else: " used=#{Enum.join(used, ",")}"
    short = Enum.map_join(ids, " ", fn "claim_" <> n -> n end)
    "  #{total} [#{short}] #{next}#{used}\n"
  end

  # the whole of what each claim is shown as, once
  defp items(w) do
    all = %{states: [:active, :suspect, :disputed, :expired, :historical, :archived], limit: 100}
    {:ok, %{claims: claims}} = ListClaims.run(w.d, "marta", all)

    for item <- claims do
      [inspect(Enum.sort(%{item | source: item.source.location})), "\n"]
    end
  end
end
