# `:timing` compares wall-clock times (IN18): run it with `mix test --include timing`.
ExUnit.start(exclude: [:timing] ++ Tejente.Knowledge.Test.S3Server.excluded())
Ecto.Adapters.SQL.Sandbox.mode(Tejente.Knowledge.Shared.Infrastructure.Repo, :manual)
