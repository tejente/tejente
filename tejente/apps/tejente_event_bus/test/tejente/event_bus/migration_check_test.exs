defmodule Tejente.EventBus.MigrationCheckTest do
  use Tejente.EventBus.Test.DataCase, async: true

  alias Tejente.EventBus.MigrationCheck

  @moduletag :tmp_dir

  defp ctx(dir, prefix \\ "shop"),
    do: %{
      app: :tejente_event_bus,
      repo: TestRepo,
      prefix: prefix,
      dir: Path.join(dir, "migrations")
    }

  defp migration(dir, name, body) do
    path = Path.join([dir, "migrations", name])
    File.mkdir_p!(Path.dirname(path))

    File.write!(
      path,
      "defmodule M#{System.unique_integer([:positive])} do\n  use Ecto.Migration\n\n#{body}\nend\n"
    )

    path
  end

  defp messages(issues), do: Enum.map(issues, & &1.message)

  describe "lint/1" do
    test "flags a non-concurrent index and a column rename", %{tmp_dir: dir} do
      path =
        migration(dir, "20260101000001_bad.exs", """
          def change do
            create index(:products, [:name], prefix: "shop")
            rename table(:products, prefix: "shop"), :name, to: :title
          end
        """)

      issues = MigrationCheck.lint([path])
      assert Enum.any?(messages(issues), &(&1 =~ "index_not_concurrently"))
      assert Enum.any?(messages(issues), &(&1 =~ "column_renamed: expand/contract"))
    end

    test "accepts destructive operations only in files marked # contract:", %{tmp_dir: dir} do
      path =
        migration(dir, "20260101000002_drop.exs", """
          # contract: products.legacy_code unused since release 1.4 (plan 2026-01-01-legacy)
          def change do
            alter table(:products, prefix: "shop") do
              remove :legacy_code
            end
          end
        """)

      assert MigrationCheck.lint([path]) == []
    end

    test "a safe migration has no issues", %{tmp_dir: dir} do
      path =
        migration(dir, "20260101000003_ok.exs", """
          def change do
            alter table(:products, prefix: "shop") do
              add :subtitle, :string
            end
          end
        """)

      assert MigrationCheck.lint([path]) == []
    end
  end

  describe "lock/2" do
    test "new migrations must be locked; locked ones are immutable", %{tmp_dir: dir} do
      ctx = ctx(dir)
      path = migration(dir, "20260101000001_a.exs", "  def change, do: :ok")

      assert [%{message: "not in migrations.lock" <> _}] = MigrationCheck.lock(ctx)
      assert [] = MigrationCheck.lock(ctx, write: true)
      assert [] = MigrationCheck.lock(ctx)

      File.write!(path, File.read!(path) <> "# edited\n")
      assert [%{message: "applied migration changed" <> _}] = MigrationCheck.lock(ctx)

      File.rm!(path)
      assert [%{message: "applied migration deleted" <> _}] = MigrationCheck.lock(ctx)
    end

    test "a new migration older than the latest locked one is rejected", %{tmp_dir: dir} do
      ctx = ctx(dir)
      migration(dir, "20260101000005_b.exs", "  def change, do: :ok")
      [] = MigrationCheck.lock(ctx, write: true)
      migration(dir, "20260101000002_old_branch.exs", "  def change, do: :ok")

      assert Enum.any?(
               messages(MigrationCheck.lock(ctx)),
               &(&1 =~ "older than the latest locked")
             )
    end
  end

  describe "shape/1" do
    test "requires schema first, the outbox and a prefix on every table/index", %{tmp_dir: dir} do
      migration(dir, "20260101000001_products.exs", """
        def change do
          create table(:products) do
            add :name, :string
          end

          create index(:products, [:name])
        end
      """)

      issues = MigrationCheck.shape(ctx(dir))
      assert Enum.any?(messages(issues), &(&1 =~ "CREATE SCHEMA IF NOT EXISTS shop"))
      assert Enum.any?(messages(issues), &(&1 =~ "Tejente.EventBus.Migration.change"))
      assert Enum.count(issues, &(&1.message =~ "missing prefix")) == 2
    end

    test "a well-formed context passes", %{tmp_dir: dir} do
      migration(dir, "20260101000001_schema.exs", """
        def change, do: execute("CREATE SCHEMA IF NOT EXISTS shop", "DROP SCHEMA shop")
      """)

      migration(dir, "20260101000002_outbox.exs", """
        def change, do: Tejente.EventBus.Migration.change(prefix: "shop")
      """)

      assert MigrationCheck.shape(ctx(dir)) == []
    end
  end

  describe "drift/2" do
    test "the outbox schemas match their tables", %{tmp_dir: dir} do
      schemas = [Tejente.EventBus.Schemas.DomainEvent, Tejente.EventBus.Schemas.Delivery]
      assert MigrationCheck.drift(ctx(dir, "event_bus_test"), schemas) == []
    end

    test "reports missing columns, wrong types and unwritable columns", %{tmp_dir: dir} do
      issues =
        MigrationCheck.drift(ctx(dir, "event_bus_test"), [Tejente.EventBus.Test.DriftingSchema])

      assert Enum.any?(messages(issues), &(&1 =~ "field renamed_away has no column"))

      assert Enum.any?(
               messages(issues),
               &(&1 =~ "field name is :integer but the column is varchar")
             )

      assert Enum.any?(messages(issues), &(&1 =~ "column payload is NOT NULL without default"))
    end

    test "a missing table is reported", %{tmp_dir: dir} do
      issues =
        MigrationCheck.drift(ctx(dir, "event_bus_test"), [Tejente.EventBus.Test.GhostSchema])

      assert [%{message: message}] = issues
      assert message =~ "table does not exist"
    end
  end

  describe "events/2" do
    defp fixture(dir, name, map) do
      path = Path.join([dir, "apps/some_contracts/test/fixtures/events", name])
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, Jason.encode!(map))
    end

    @events [{:some_contracts, Tejente.EventBus.Test.SomethingHappened}]

    test "every event needs a frozen fixture", %{tmp_dir: dir} do
      assert [%{message: message}] = MigrationCheck.events(dir, @events)
      assert message =~ "has no frozen payload fixture"
    end

    test "stored payloads (current and older variants) must decode", %{tmp_dir: dir} do
      fixture(dir, "test.something.happened.v1.json", %{"id" => "1", "value" => 2})
      assert MigrationCheck.events(dir, @events) == []

      fixture(dir, "test.something.happened.v1.before-rename.json", %{"id" => "1", "amount" => 2})
      assert [%{message: message}] = MigrationCheck.events(dir, @events)
      assert message =~ "cannot decode this stored payload"
    end
  end
end
