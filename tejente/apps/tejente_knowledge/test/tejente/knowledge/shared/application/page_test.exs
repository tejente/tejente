defmodule Tejente.Knowledge.Shared.Application.PageTest do
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Shared.Application.Page
  alias Tejente.Knowledge.Shared.Domain.DomainError

  test "PG1 without a limit the default applies, and one out of range is refused" do
    assert Page.limit!(nil, 20, 100) == 20
    assert Page.limit!(1, 20, 100) == 1
    assert Page.limit!(100, 20, 100) == 100

    for wrong <- [0, -1, 101, "5", 2.0] do
      error = assert_raise DomainError, fn -> Page.limit!(wrong, 20, 100) end
      assert {error.code, error.message} == {:invalid_input, "limit must be between 1 and 100"}
    end
  end

  test "PG2 a cursor gives back the key it was made from, and no cursor is the first page" do
    key = {-1_765_000_000_000_000, "work_1"}
    assert Page.cursor!(:work, Page.encode(:work, key)) == key
    assert Page.cursor!(:work, nil) == nil
  end

  # Somebody may hold one from before a release: the text of a cursor does not change.
  test "PG2 a cursor given by an earlier release is still read" do
    assert Page.encode(:work, {1, "work_1"}) == "g2gCdwR3b3JraAJhAW0AAAAGd29ya18x"
    assert Page.cursor!(:work, "g2gCdwR3b3JraAJhAW0AAAAGd29ya18x") == {1, "work_1"}
  end

  test "RQ4 a cursor that cannot be read, of another list or of another shape is refused" do
    unknown_atom = <<131, 119, 22, "no_such_atom_in_the_vm">>

    wrong = [
      "",
      "not base64!",
      42,
      Base.url_encode64("not a term", padding: false),
      Base.url_encode64(unknown_atom, padding: false),
      Page.encode(:entity, {1, "entity_1"}),
      Page.encode(:work, "no tuple")
    ]

    for cursor <- wrong do
      error = assert_raise DomainError, fn -> Page.cursor!(:work, cursor, &is_tuple/1) end

      assert {error.code, error.message} ==
               {:invalid_cursor, "Unknown cursor: start again without one"}
    end
  end
end
