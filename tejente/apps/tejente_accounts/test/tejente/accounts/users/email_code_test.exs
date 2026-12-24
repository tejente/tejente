defmodule Tejente.Accounts.Users.EmailCodeTest do
  # ON38: the six-digit code that confirms the e-mail of an account that does not exist yet.
  use ExUnit.Case, async: true

  alias Tejente.Accounts.Test.{Clock, Deps, InMemoryEmailCodeRepository, Mothers}

  alias Tejente.Accounts.Users.Application.{
    RequestEmailCode,
    RequestLoginCode,
    VerifyEmailCode,
    VerifyLoginCode
  }

  @email "ana@example.com"

  setup do: {:ok, deps: Deps.users()}

  defp request(deps, email \\ @email, ip \\ "203.0.113.7"),
    do: RequestEmailCode.run(%{email: email, ip: ip}, deps)

  defp issue(deps, email \\ @email) do
    {:ok, %{request_id: id, delivery: %{code: code}}} = request(deps, email)
    {id, code}
  end

  defp verify(deps, id, code, email \\ @email),
    do: VerifyEmailCode.run(%{email: email, request_id: id, code: code}, deps)

  defp wrong(code), do: if(code == "000000", do: "000001", else: "000000")

  test "ON38 an e-mail without account gets a six-digit code that lives ten minutes", ctx do
    assert {:ok, %{request_id: id, delivery: %{to: @email, code: code, expires_at: expires_at}}} =
             request(ctx.deps, "  ANA@Example.com ")

    assert code =~ ~r/^\d{6}$/
    assert {:ok, _} = Ecto.UUID.cast(id)
    assert DateTime.diff(expires_at, Clock.utc_now(), :minute) == 10

    [row] = InMemoryEmailCodeRepository.all()
    refute inspect(row) =~ code
    refute row.ip_hash =~ "203.0.113.7"
  end

  test "ON38 an e-mail with an account, or not an e-mail, gets no code", ctx do
    user = Mothers.registered_user([], ctx.deps)

    assert {:error, :email_taken} = request(ctx.deps, user.email)
    assert {:error, :invalid_email} = request(ctx.deps, "ana")
    assert {:error, :invalid_email} = request(ctx.deps, nil)
    assert InMemoryEmailCodeRepository.all() == []
  end

  test "OR7 a visitor is answered the same for an e-mail with an account, and no code confirms it",
       ctx do
    user = Mothers.registered_user([], ctx.deps)
    ask = fn email -> RequestEmailCode.run(%{email: email, ip: "1", visitor: true}, ctx.deps) end

    assert {:ok, %{request_id: id, delivery: %{to: to, code: nil}} = known} = ask.(user.email)
    assert to == user.email
    assert {:ok, %{delivery: %{code: <<_::binary-size(6)>>}} = new} = ask.(@email)
    assert Map.keys(known) == Map.keys(new)
    assert {:error, :invalid_code} = verify(ctx.deps, id, nil, user.email)
    assert {:error, :invalid_code} = verify(ctx.deps, id, "", user.email)

    # and it counts for the limit just the same
    for _ <- 1..2, do: assert({:ok, _} = ask.(user.email))
    assert {:error, :too_many_requests} = ask.(user.email)
  end

  test "ON38 the right code is accepted once, ignoring case and spaces of the e-mail", ctx do
    {id, code} = issue(ctx.deps)

    assert :ok = verify(ctx.deps, id, " #{code} ", " ANA@example.com")
    assert {:error, :invalid_code} = verify(ctx.deps, id, code)
  end

  test "ON38 wrong, expired, unknown and another e-mail get the same refusal", ctx do
    {id, code} = issue(ctx.deps)

    for {request_id, given, email} <- [
          {id, wrong(code), @email},
          {id, code, "eva@example.com"},
          {Ecto.UUID.generate(), code, @email},
          {"nonsense", code, @email},
          {nil, nil, nil}
        ] do
      assert {:error, :invalid_code} = verify(ctx.deps, request_id, given, email)
    end

    Clock.advance(11, :minute)
    assert {:error, :invalid_code} = verify(ctx.deps, id, code)
  end

  test "ON38 after five tries the right code no longer works", ctx do
    {id, code} = issue(ctx.deps)

    for _ <- 1..5, do: assert({:error, :invalid_code} = verify(ctx.deps, id, wrong(code)))

    assert {:error, :invalid_code} = verify(ctx.deps, id, code)
  end

  test "ON38 three codes per e-mail and hour", ctx do
    for _ <- 1..3, do: assert({:ok, _} = request(ctx.deps))
    assert {:error, :too_many_requests} = request(ctx.deps, @email, "203.0.113.8")

    Clock.advance(61, :minute)
    assert {:ok, _} = request(ctx.deps)
  end

  test "ON38 ten codes per address and hour", ctx do
    for n <- 1..10, do: assert({:ok, _} = request(ctx.deps, "p#{n}@example.com"))

    assert {:error, :too_many_requests} = request(ctx.deps, "p11@example.com")
    assert {:ok, _} = request(ctx.deps, "p11@example.com", "203.0.113.8")
  end

  test "ON38 a sign-in code does not confirm an e-mail, nor a confirmation code sign in", ctx do
    user = Mothers.registered_user([], ctx.deps)

    {:ok, %{request_id: login_id, delivery: %{code: login_code}}} =
      RequestLoginCode.run(%{email: user.email, ip: "203.0.113.7"}, ctx.deps)

    assert {:error, :invalid_code} = verify(ctx.deps, login_id, login_code, user.email)

    {id, code} = issue(ctx.deps)

    assert {:error, :invalid_code} =
             VerifyLoginCode.run(%{email: @email, request_id: id, code: code}, ctx.deps)
  end
end
