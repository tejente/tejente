defmodule Tejente.Accounts.Users.LocaleTest do
  # I18N1: the language of an account, changed only by its owner.
  use ExUnit.Case, async: true

  alias Tejente.Accounts.Test.{Deps, Mothers}
  alias Tejente.Accounts.Users.Application.{ChangeLocale, FindLocale, FindLocaleByEmail}
  alias Tejente.Shared.Actor

  setup do
    deps = Deps.users()
    user = Mothers.registered_user([], deps)
    {:ok, deps: deps, user: user, actor: Actor.user(user.id, [])}
  end

  test "I18N1 a new account has no language chosen", %{deps: deps, actor: actor} do
    assert {:ok, nil} = FindLocale.run(%{actor: actor}, deps)
  end

  test "I18N1 a person changes their own language and reads it back", %{deps: deps, actor: actor} do
    assert :ok = ChangeLocale.run(%{actor: actor, locale: "es"}, deps)
    assert {:ok, "es"} = FindLocale.run(%{actor: actor}, deps)
    assert :ok = ChangeLocale.run(%{actor: actor, locale: "en"}, deps)
    assert {:ok, "en"} = FindLocale.run(%{actor: actor}, deps)
  end

  test "I18N1 nil clears the choice", %{deps: deps, actor: actor} do
    :ok = ChangeLocale.run(%{actor: actor, locale: "es"}, deps)
    assert :ok = ChangeLocale.run(%{actor: actor, locale: nil}, deps)
    assert {:ok, nil} = FindLocale.run(%{actor: actor}, deps)
  end

  test "I18N1 it changes only the actor's account, never another", %{deps: deps, actor: actor} do
    other = Mothers.registered_user([], deps)
    :ok = ChangeLocale.run(%{actor: actor, locale: "es"}, deps)
    assert {:ok, nil} = FindLocale.run(%{actor: Actor.user(other.id, [])}, deps)
  end

  test "I18N1 anonymous, agent and system actors cannot change a language", %{deps: deps} do
    for actor <- [Actor.anonymous(), Actor.system(), nil] do
      assert {:error, {:forbidden, :user}} = ChangeLocale.run(%{actor: actor, locale: "es"}, deps)
    end
  end

  test "I18N1 a value that is not a language code is refused", %{deps: deps, actor: actor} do
    for bad <- ["", "ES", "español", "e", "en_US", "<script>", 12] do
      assert {:error, :invalid_locale} = ChangeLocale.run(%{actor: actor, locale: bad}, deps)
    end
  end

  test "I18N1 only a user reads a language", %{deps: deps} do
    assert {:ok, nil} = FindLocale.run(%{actor: Actor.anonymous()}, deps)
  end

  test "I18N2 the system finds the language of an e-mail; nobody else, and an unknown e-mail has none",
       %{deps: deps, user: user, actor: actor} do
    email = user.email
    assert {:ok, nil} = FindLocaleByEmail.run(%{actor: Actor.system(), email: email}, deps)
    :ok = ChangeLocale.run(%{actor: actor, locale: "es"}, deps)
    assert {:ok, "es"} = FindLocaleByEmail.run(%{actor: Actor.system(), email: email}, deps)

    assert {:ok, nil} = FindLocaleByEmail.run(%{actor: actor, email: email}, deps)
    assert {:ok, nil} = FindLocaleByEmail.run(%{actor: Actor.anonymous(), email: email}, deps)

    assert {:ok, nil} =
             FindLocaleByEmail.run(%{actor: Actor.system(), email: "nobody@example.com"}, deps)

    assert {:ok, nil} = FindLocaleByEmail.run(%{actor: Actor.system(), email: nil}, deps)
  end
end
