defmodule Tejente.Knowledge.Skills.Infrastructure.EctoSkillStore do
  @moduledoc "Skills and versions: the object in `data`, the area, name, skill and state beside it to filter."
  @behaviour Tejente.Knowledge.Skills.Domain.SkillStore

  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}
  alias Tejente.Knowledge.Skills.Domain.Skill

  @impl true
  def get(reader, id) do
    case Sql.objects(
           "SELECT data FROM knowledge.skills WHERE network_id = $1 AND id = $2" <>
             Sql.for_update(reader),
           [Sql.network(reader), id]
         ) do
      [skill] -> skill
      [] -> nil
    end
  end

  @impl true
  def get_many(_reader, []), do: []

  def get_many(reader, ids) do
    Sql.objects(
      "SELECT data FROM knowledge.skills WHERE network_id = $1 AND id = ANY($2)" <>
        Sql.for_update(reader),
      [Sql.network(reader), ids]
    )
  end

  @impl true
  def find(reader, area, name) do
    case Sql.objects(
           "SELECT data FROM knowledge.skills WHERE network_id = $1 AND area = $2 AND name = $3" <>
             Sql.for_update(reader),
           [Sql.network(reader), area, name]
         ) do
      [skill] -> skill
      [] -> nil
    end
  end

  @impl true
  def list(reader, f) do
    Sql.objects(
      """
      SELECT data FROM knowledge.skills
      WHERE network_id = $1 AND ($2::text[] IS NULL OR area = ANY($2))
      ORDER BY seq
      """ <> Sql.for_update(reader),
      [Sql.network(reader), f[:areas]]
    )
  end

  @impl true
  def system(reader) do
    case Sql.objects(
           "SELECT data FROM knowledge.skills WHERE network_id = $1 AND kind = 'system'" <>
             Sql.for_update(reader),
           [Sql.network(reader)]
         ) do
      [skill] -> skill
      [] -> nil
    end
  end

  @impl true
  def save(tx, skill) do
    :ok = one_system!(tx, skill)

    Sql.run(
      """
      INSERT INTO knowledge.skills (network_id, id, area, name, kind, data)
      VALUES ($1, $2, $3, $4, $5, $6)
      ON CONFLICT (network_id, id) DO UPDATE SET area = $3, name = $4, data = $6
      """,
      [
        Sql.network(tx),
        skill.id,
        skill.area,
        skill.name,
        Atom.to_string(skill.kind),
        data(skill)
      ]
    )

    :ok
  end

  # an area skill is stored as before the kind existed, so the previous release reads it (ADR-081);
  # it decodes with the default
  defp data(%Skill{kind: :area} = skill), do: Codec.encode_without(skill, [:kind])
  defp data(skill), do: Codec.encode(skill)

  # SS2: the partial unique index is the net; this says it in the words of the domain
  defp one_system!(tx, %Skill{kind: :system, id: id}) do
    case system(tx) do
      %{id: other} when other != id ->
        raise DomainError.new(:system_skill_exists, "The network already has a system skill")

      _ ->
        :ok
    end
  end

  defp one_system!(_tx, _skill), do: :ok

  @impl true
  def get_version(reader, id) do
    case Sql.objects(
           "SELECT data FROM knowledge.skill_versions WHERE network_id = $1 AND id = $2" <>
             Sql.for_update(reader),
           [Sql.network(reader), id]
         ) do
      [version] -> version
      [] -> nil
    end
  end

  @impl true
  def versions(reader, skill_id) do
    Sql.objects(
      "SELECT data FROM knowledge.skill_versions WHERE network_id = $1 AND skill_id = $2 ORDER BY seq" <>
        Sql.for_update(reader),
      [Sql.network(reader), skill_id]
    )
  end

  @impl true
  def versions_of(_reader, []), do: []

  def versions_of(reader, skill_ids) do
    Sql.objects(
      "SELECT data FROM knowledge.skill_versions WHERE network_id = $1 AND skill_id = ANY($2) ORDER BY seq" <>
        Sql.for_update(reader),
      [Sql.network(reader), skill_ids]
    )
  end

  @impl true
  def list_versions(reader, f) do
    Sql.objects(
      """
      SELECT data FROM knowledge.skill_versions
      WHERE network_id = $1
        AND ($2::text[] IS NULL OR area = ANY($2))
        AND ($3::text[] IS NULL OR state = ANY($3))
      ORDER BY seq
      """ <> Sql.for_update(reader),
      [Sql.network(reader), f[:areas], f[:states] && Enum.map(f[:states], &Atom.to_string/1)]
    )
  end

  @impl true
  def save_version(tx, version) do
    Sql.run(
      """
      INSERT INTO knowledge.skill_versions (network_id, id, skill_id, area, state, data)
      VALUES ($1, $2, $3, $4, $5, $6)
      ON CONFLICT (network_id, id) DO UPDATE SET area = $4, state = $5, data = $6
      """,
      [
        Sql.network(tx),
        version.id,
        version.skill_id,
        version.area,
        Atom.to_string(version.state),
        Codec.encode(version)
      ]
    )

    :ok
  end

  @impl true
  def get_install(reader, skill_id, actor, key_id) do
    case Sql.objects(
           """
           SELECT data FROM knowledge.skill_installs
           WHERE network_id = $1 AND skill_id = $2 AND actor = $3 AND key_id = $4
           """ <> Sql.for_update(reader),
           [Sql.network(reader), skill_id, actor, key_id]
         ) do
      [install] -> install
      [] -> nil
    end
  end

  @impl true
  def installs_of(reader, actor, key_id) do
    Sql.objects(
      "SELECT data FROM knowledge.skill_installs WHERE network_id = $1 AND actor = $2 AND key_id = $3 ORDER BY seq" <>
        Sql.for_update(reader),
      [Sql.network(reader), actor, key_id]
    )
  end

  @impl true
  def installs(reader, skill_id) do
    Sql.objects(
      "SELECT data FROM knowledge.skill_installs WHERE network_id = $1 AND skill_id = $2 ORDER BY seq" <>
        Sql.for_update(reader),
      [Sql.network(reader), skill_id]
    )
  end

  @impl true
  def installs_for(_reader, []), do: []

  def installs_for(reader, skill_ids) do
    Sql.objects(
      "SELECT data FROM knowledge.skill_installs WHERE network_id = $1 AND skill_id = ANY($2) ORDER BY seq" <>
        Sql.for_update(reader),
      [Sql.network(reader), skill_ids]
    )
  end

  @impl true
  def save_install(tx, install) do
    Sql.run(
      """
      INSERT INTO knowledge.skill_installs (network_id, id, skill_id, area, actor, key_id, data)
      VALUES ($1, $2, $3, $4, $5, $6, $7)
      ON CONFLICT (network_id, id) DO UPDATE SET area = $4, data = $7
      """,
      [
        Sql.network(tx),
        install.id,
        install.skill_id,
        install.area,
        install.actor,
        install.key_id,
        Codec.encode(install)
      ]
    )

    :ok
  end

  @impl true
  def get_refusal(reader, skill_id, actor, key_id) do
    rows =
      Sql.rows(
        """
        SELECT core, refused_at FROM knowledge.skill_refusals
        WHERE network_id = $1 AND skill_id = $2 AND actor = $3 AND key_id = $4
        """,
        [Sql.network(reader), skill_id, actor, key_id]
      )

    case rows do
      [[core, at]] ->
        at = DateTime.from_naive!(at, "Etc/UTC")
        %{skill_id: skill_id, actor: actor, key_id: key_id, core: core, at: at}

      [] ->
        nil
    end
  end

  @impl true
  def save_refusal(tx, refusal) do
    Sql.run(
      """
      INSERT INTO knowledge.skill_refusals (network_id, skill_id, actor, key_id, core, refused_at)
      VALUES ($1, $2, $3, $4, $5, $6)
      ON CONFLICT (network_id, skill_id, actor, key_id) DO UPDATE SET core = $5, refused_at = $6
      """,
      [
        Sql.network(tx),
        refusal.skill_id,
        refusal.actor,
        refusal.key_id,
        refusal.core,
        refusal.at
      ]
    )

    :ok
  end

  @impl true
  def delete_refusal(tx, skill_id, actor, key_id) do
    Sql.run(
      """
      DELETE FROM knowledge.skill_refusals
      WHERE network_id = $1 AND skill_id = $2 AND actor = $3 AND key_id = $4
      """,
      [Sql.network(tx), skill_id, actor, key_id]
    )

    :ok
  end
end
