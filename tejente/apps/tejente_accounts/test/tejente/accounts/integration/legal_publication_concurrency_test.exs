defmodule Tejente.Accounts.Integration.LegalPublicationConcurrencyTest do
  @moduledoc "LT5: two publications from the same number, at once and on two real connections."
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Tejente.Accounts.LegalTexts.Application.PublishLegalTexts
  alias Tejente.Accounts.LegalTexts.Infrastructure.Persistence.EctoPublicationRepository
  alias Tejente.Accounts.Shared.Infrastructure.Repo
  alias Tejente.Shared.Actor

  # both read what is in force before either writes
  defmodule BothRead do
    @moduledoc false
    def latest do
      latest = EctoPublicationRepository.latest()
      send(:legal_publication_test, {:read, self()})

      receive do
        :write -> latest
      after
        5_000 -> raise "the other publication never read"
      end
    end

    defdelegate insert(publication), to: EctoPublicationRepository
  end

  setup do
    clean = fn ->
      Sandbox.unboxed_run(Repo, fn -> Repo.query!("DELETE FROM accounts.legal_publications") end)
    end

    clean.()
    on_exit(clean)
  end

  test "LT5 of two at once one is published and the other is told" do
    Process.register(self(), :legal_publication_test)
    deps = %{repository: BothRead, clock: Tejente.Shared.Clock}

    tasks =
      for text <- ["one", "two"] do
        Task.async(fn ->
          :ok = Sandbox.checkout(Repo, sandbox: false)

          PublishLegalTexts.run(
            %{
              actor: Actor.user(Ecto.UUID.generate(), ["accounts.legal_texts.manage"]),
              based_on: 0,
              operator_name: "Estudio",
              operator_contact: "legal@estudio.example",
              terms_en: text,
              privacy_en: text
            },
            deps
          )
        end)
      end

    readers = for _ <- tasks, do: receive(do: ({:read, pid} -> pid))
    Enum.each(readers, &send(&1, :write))
    results = Task.await_many(tasks, 15_000)

    assert [{:error, {:stale, 1}}, {:ok, {:published, %{number: 1}}}] = Enum.sort(results)

    assert %{rows: [[1]]} =
             Sandbox.unboxed_run(Repo, fn ->
               Repo.query!("SELECT count(*) FROM accounts.legal_publications")
             end)
  end
end
