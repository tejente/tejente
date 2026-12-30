# `:timing` compares wall-clock times (IN18): run it with `mix test --include timing`.
# `:saved_answers` compares the reads with what the code before SPRINT-160 to 163 answered, some 70 s of tests
# that proved the change. Run them when the reads change again: `mix test --only saved_answers`. A change that
# means to change an answer writes them again with `SAVE_ANSWERS=1`.
ExUnit.start(exclude: [:timing, :saved_answers] ++ Tejente.Knowledge.Test.S3Server.excluded())
Ecto.Adapters.SQL.Sandbox.mode(Tejente.Knowledge.Shared.Infrastructure.Repo, :manual)
