defmodule TejenteWeb.UnnamedStatementsTest do
  @moduledoc """
  PgBouncer in `transaction` mode cannot keep a named prepared statement, so no repo may leave one.
  Each repo gets a connection of its own (outside the sandbox, so nothing was prepared on it before),
  runs every kind of operation and then asks Postgres what it holds in `pg_prepared_statements`.
  """
  use ExUnit.Case, async: true

  import Ecto.Query

  defmodule Probe do
    use Ecto.Schema

    schema "statement_probe" do
      field(:name, :string)
      belongs_to(:parent, __MODULE__)
      has_many(:children, __MODULE__, foreign_key: :parent_id)
    end
  end

  for repo <- [
        Tejente.Accounts.Shared.Infrastructure.Repo,
        Tejente.Knowledge.Shared.Infrastructure.Repo,
        Tejente.Networks.Shared.Infrastructure.Repo
      ] do
    @repo repo

    test "#{inspect(repo)} leaves no named prepared statement" do
      on_own_connection(@repo, fn repo ->
        run_every_operation(repo)
        assert prepared_names(repo) == []

        # the check does see a named statement: an option of the call wins over the repo's default
        repo.all(from(p in Probe, where: p.id > 0), prepare: :named)
        assert ["ecto_" <> _] = prepared_names(repo)
      end)
    end
  end

  defp on_own_connection(repo, fun) do
    {:ok, pid} = repo.start_link(name: nil, pool: DBConnection.ConnectionPool, pool_size: 1)
    previous = repo.put_dynamic_repo(pid)

    try do
      # everything on the same connection, and rolled back at the end (the table is temporary too)
      assert {:error, :done} =
               repo.transaction(fn ->
                 repo.query!(
                   "CREATE TEMPORARY TABLE statement_probe (id bigserial PRIMARY KEY, name text, parent_id bigint)"
                 )

                 fun.(repo)
                 repo.rollback(:done)
               end)
    after
      repo.put_dynamic_repo(previous)
      Supervisor.stop(pid)
    end
  end

  defp prepared_names(repo),
    do:
      "SELECT name FROM pg_prepared_statements"
      |> repo.query!()
      |> Map.fetch!(:rows)
      |> List.flatten()

  defp run_every_operation(repo) do
    by_id = fn id -> from(p in Probe, where: p.id == ^id) end

    parent = repo.insert!(%Probe{name: "parent"})
    {:ok, child} = repo.insert(%Probe{name: "child", parent_id: parent.id})
    {1, _} = repo.insert_all(Probe, [%{name: "bulk"}])
    {1, _} = repo.insert_all("statement_probe", [%{name: "schemaless"}])
    child = repo.update!(Ecto.Changeset.change(child, name: "renamed"))
    repo.insert_or_update!(Ecto.Changeset.change(%Probe{}, name: "new"))

    repo.all(Probe)
    repo.all_by(Probe, name: "bulk")
    repo.get!(Probe, parent.id)
    repo.get_by!(Probe, name: "renamed")
    repo.one!(by_id.(parent.id))
    true = repo.exists?(by_id.(parent.id))
    5 = repo.aggregate(Probe, :count)
    repo.aggregate(Probe, :max, :id)
    repo.reload!(parent)
    %{children: [_]} = repo.preload(parent, :children)
    repo.all(from(p in Probe, preload: :parent))
    5 = Probe |> repo.stream() |> Enum.count()

    {1, _} = repo.update_all(by_id.(child.id), set: [name: "all"])
    repo.delete!(child)
    {1, _} = repo.delete_all(by_id.(parent.id))

    {:ok, _} =
      Ecto.Multi.new()
      |> Ecto.Multi.insert(:insert, %Probe{name: "multi"})
      |> Ecto.Multi.update(:update, &Ecto.Changeset.change(&1.insert, name: "multi2"))
      |> Ecto.Multi.insert_all(:insert_all, Probe, [%{name: "multi3"}])
      |> Ecto.Multi.all(:all, Probe)
      |> Ecto.Multi.update_all(:update_all, Probe, set: [name: "x"])
      |> Ecto.Multi.delete(:delete, & &1.update)
      |> Ecto.Multi.delete_all(:delete_all, Probe)
      |> repo.transaction()
  end
end
