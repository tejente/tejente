defmodule Tejente.Knowledge.Test.AreaWorld do
  @moduledoc """
  A world of areas for the reads inside an area (MG3, MG4): `building-solutions` with `facades`
  (and `windows` below it), `roofs` and the partners' `secrets`; `regulations` and `projects` as
  other areas, and `partners` that only partners see.
  """
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Test.Contracts.Helpers
  alias Tejente.Knowledge.Test.Fixture

  @partners [owner: "role:partner", visibility: "role:partner"]

  def setup do
    Fixture.setup(
      areas: [
        area("regulations"),
        area("projects"),
        area("partners", @partners),
        area("building-solutions"),
        area("facades", parent: "building-solutions"),
        area("windows", parent: "facades"),
        area("roofs", parent: "building-solutions"),
        area("secrets", [parent: "building-solutions"] ++ @partners)
      ]
    )
  end

  defp area(id, fields \\ []) do
    {visibility, fields} = Keyword.pop(fields, :visibility, "internal")

    struct!(
      Area,
      Keyword.merge(
        [
          id: id,
          owner: "role:site-manager",
          policy: Fixture.policy(default_visibility: visibility)
        ],
        fields
      )
    )
  end

  @doc "Saves a claim of `area`."
  def claim(w, id, area, fields \\ []) do
    :ok = w.d.claims.save(Fixture.tx(w.d), Helpers.claim(id, [area: area] ++ fields))
    id
  end

  @doc "`count` claims of `area` named `<prefix>-<n>`."
  def claims(w, prefix, area, count, fields \\ []),
    do: Enum.map(1..count//1, &claim(w, "#{prefix}-#{&1}", area, fields))

  def link(w, from, to, type \\ :depends_on), do: Fixture.link(w, from, to, type)

  @doc "An open question of `area`."
  def question(w, id, area) do
    :ok = w.d.gaps.save(Fixture.tx(w.d), Helpers.gap(id, area: area))
  end
end
