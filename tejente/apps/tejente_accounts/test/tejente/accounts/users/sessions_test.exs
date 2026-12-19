defmodule Tejente.Accounts.Users.SessionsTest do
  # AUTH16: a person sees their open sessions and closes them.
  use ExUnit.Case, async: true

  alias Tejente.Accounts.Test.{Clock, Deps, Mothers}

  alias Tejente.Accounts.Users.Application.{
    FindActorBySessionToken,
    ListSessions,
    LogIn,
    RevokeOtherSessions,
    RevokeSession
  }

  alias Tejente.Shared.Actor

  setup do
    deps = Deps.users()
    user = Mothers.registered_user([], deps)
    login = &LogIn.run(%{email: user.email, password: user.password, user_agent: &1}, deps)

    {:ok, laptop} = login.("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) Safari/605.1.15")
    Clock.advance(2 * 86_400, :second)
    {:ok, phone} = login.("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0) Safari/604.1")

    {:ok, deps: deps, user: user, laptop: laptop, phone: phone, actor: Actor.user(user.id, [])}
  end

  defp list(ctx, token \\ nil) do
    {:ok, sessions} =
      ListSessions.run(%{actor: ctx.actor, session_token: token || ctx.phone}, ctx.deps)

    sessions
  end

  test "AUTH16 lists the open sessions, newest first, with their browser and the current one marked",
       ctx do
    assert [newest, oldest] = list(ctx)

    assert newest.current and not oldest.current
    assert newest.user_agent =~ "iPhone" and oldest.user_agent =~ "Macintosh"
    assert DateTime.compare(newest.inserted_at, oldest.inserted_at) == :gt
    assert is_binary(newest.id) and newest.id != oldest.id
  end

  test "AUTH16 a session of the forced change is not listed, nor are those of others", ctx do
    {:ok, %{temporary_password: pw}} =
      Tejente.Accounts.Users.Application.CreateTemporaryUser.run(
        %{
          actor:
            Actor.user(Tejente.Accounts.Test.Generators.random_uuid(), [
              "accounts.user.create_temporary"
            ]),
          id: Tejente.Accounts.Test.Generators.random_uuid(),
          email: "new@example.com"
        },
        ctx.deps
      )

    {:password_change_required, _} =
      LogIn.run(%{email: "new@example.com", password: pw}, ctx.deps)

    assert length(list(ctx)) == 2
  end

  test "AUTH16 closes one session of one's own", ctx do
    [_current, other] = list(ctx)

    assert :ok = RevokeSession.run(%{actor: ctx.actor, id: other.id}, ctx.deps)

    assert {:error, :invalid_token} = FindActorBySessionToken.run(%{token: ctx.laptop}, ctx.deps)
    assert {:ok, _} = FindActorBySessionToken.run(%{token: ctx.phone}, ctx.deps)
    assert [%{current: true}] = list(ctx)
  end

  test "AUTH16 closing a session of somebody else is refused, and nothing is closed", ctx do
    stranger = Mothers.registered_user([], ctx.deps)
    {:ok, theirs} = LogIn.run(%{email: stranger.email, password: stranger.password}, ctx.deps)

    {:ok, [%{id: their_id}]} =
      ListSessions.run(%{actor: Actor.user(stranger.id, []), session_token: theirs}, ctx.deps)

    assert {:error, :not_found} = RevokeSession.run(%{actor: ctx.actor, id: their_id}, ctx.deps)
    assert {:ok, _} = FindActorBySessionToken.run(%{token: theirs}, ctx.deps)
  end

  test "AUTH16 closes all the others and keeps the current one", ctx do
    assert :ok = RevokeOtherSessions.run(%{actor: ctx.actor, session_token: ctx.phone}, ctx.deps)

    assert {:error, :invalid_token} = FindActorBySessionToken.run(%{token: ctx.laptop}, ctx.deps)
    assert {:ok, _} = FindActorBySessionToken.run(%{token: ctx.phone}, ctx.deps)
  end

  test "AUTH16 only a person has sessions to see", ctx do
    assert {:error, {:forbidden, :user}} =
             ListSessions.run(%{actor: Actor.anonymous(), session_token: ctx.phone}, ctx.deps)
  end
end
