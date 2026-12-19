defmodule Tejente.Knowledge.Skills.Infrastructure.EctoSkillStore do
  @moduledoc "Skills and versions: the object in `data`, the area, name, skill and state beside it to filter."
  @behaviour Tejente.Knowledge.Skills.Domain.SkillStore

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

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
  def save(tx, skill) do
    Sql.run(
      """
      INSERT INTO knowledge.skills (network_id, id, area, name, data)
      VALUES ($1, $2, $3, $4, $5)
      ON CONFLICT (network_id, id) DO UPDATE SET area = $3, name = $4, data = $5
      """,
      [Sql.network(tx), skill.id, skill.area, skill.name, Codec.encode(skill)]
    )

    :ok
  end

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
end
