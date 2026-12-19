defmodule Tejente.Shared.ValueObjectTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Tejente.Shared.ValueObject

  defmodule Name do
    use Tejente.Shared.ValueObject
    @impl true
    def new(raw),
      do: Tejente.Shared.ValueObject.build(__MODULE__, Tejente.Shared.ValueObject.text(raw, 1..3))
  end

  describe "text/2" do
    property "accepts trimmed strings whose length is inside the range" do
      check all(s <- string(:printable, min_length: 1, max_length: 10)) do
        trimmed = String.trim(s)

        if trimmed == "" do
          assert ValueObject.text(s, 1..10) == {:error, :length}
        else
          assert ValueObject.text(s, 1..10) == {:ok, trimmed}
        end
      end
    end

    test "rejects strings above the upper bound" do
      assert ValueObject.text(String.duplicate("a", 11), 1..10) == {:error, :length}
    end

    test "rejects non binaries and invalid UTF-8" do
      assert ValueObject.text(42, 1..10) == {:error, :type}
      assert ValueObject.text(<<0xFF>>, 1..10) == {:error, :encoding}
    end
  end

  test "build/2 wraps values and errors" do
    assert {:ok, %Name{value: "abc"}} = Name.new(" abc ")
    assert {:error, {:invalid, Name, :length}} = Name.new("abcd")
    assert Name.value(Name.new!("ab")) == "ab"
    assert_raise ArgumentError, fn -> Name.new!("") end
  end
end
