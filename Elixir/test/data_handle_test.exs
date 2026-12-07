defmodule LingoFuse.DataHandleTest do
  @moduledoc """
  Exercises the payload buffer: geometry, fixed width accessors, NUL framed
  strings, JSON and the two handle lifetimes.

  The wire format is shared with twenty other bindings, so the assertions
  check byte level results (little endian, NUL terminator) rather than only
  round trips.
  """

  use ExUnit.Case, async: false

  alias LingoFuse.DataHandle

  test "a new handle is empty and starts at position zero" do
    handle = DataHandle.new("probe")

    assert DataHandle.size(handle) == 0
    assert DataHandle.pos(handle) == 0
    assert DataHandle.to_binary(handle) == <<>>

    DataHandle.close(handle)
  end

  test "fixed width integers are written little endian" do
    handle = DataHandle.new("ints")

    assert :ok = DataHandle.write_int32(handle, 1)
    assert :ok = DataHandle.write_uint16(handle, 0x1234)
    assert :ok = DataHandle.write_int8(handle, -1)

    assert DataHandle.to_binary(handle) == <<1, 0, 0, 0, 0x34, 0x12, 0xFF>>
    assert DataHandle.size(handle) == 7

    DataHandle.close(handle)
  end

  test "every accessor round trips inside one buffer" do
    handle = DataHandle.new("round")

    values = [
      {:int8, -128},
      {:uint8, 200},
      {:int16, -32768},
      {:uint16, 65535},
      {:int32, -2_147_483_648},
      {:uint32, 4_294_967_295},
      {:int64, -9_223_372_036_854_775_808},
      {:uint64, 18_446_744_073_709_551_615},
      {:double, 3.141592653589793}
    ]

    Enum.each(values, fn {kind, value} ->
      :ok = apply(DataHandle, :"write_#{kind}", [handle, value])
    end)

    :ok = DataHandle.write_single(handle, 3.14)
    _ = DataHandle.set_pos(handle, 0)

    Enum.each(values, fn {kind, value} ->
      assert apply(DataHandle, :"read_#{kind}", [handle]) == value
    end)

    assert_in_delta DataHandle.read_single(handle), 3.14, 1.0e-5
    assert DataHandle.pos(handle) == DataHandle.size(handle)

    DataHandle.close(handle)
  end

  test "strings are NUL terminated on write and stop at the terminator on read" do
    handle = DataHandle.new("strings")

    assert :ok = DataHandle.write_string(handle, "hello")
    assert DataHandle.to_binary(handle) == "hello" <> <<0>>

    assert :ok = DataHandle.write_string(handle, "中文<>")
    _ = DataHandle.set_pos(handle, 0)

    assert DataHandle.read_string(handle) == "hello"
    assert DataHandle.read_string(handle) == "中文<>"
    assert DataHandle.pos(handle) == DataHandle.size(handle)

    DataHandle.close(handle)
  end

  test "read_string tolerates a buffer without a terminator" do
    handle = DataHandle.new_filled("raw", "unterminated")

    assert DataHandle.read_string(handle) == "unterminated"

    DataHandle.close(handle)
  end

  test "writing beyond the end resizes the buffer, set_size truncates" do
    handle = DataHandle.new("geometry")

    assert 4 = DataHandle.write(handle, <<1, 2, 3, 4>>)
    assert :ok = DataHandle.set_size(handle, 2)
    assert DataHandle.size(handle) == 2
    assert DataHandle.to_binary(handle) == <<1, 2>>

    # Appending after a truncation must grow the buffer again. The cursor was
    # not moved by set_size/2, so the byte lands right after the kept prefix.
    assert 1 = DataHandle.write(handle, <<9>>)
    assert DataHandle.to_binary(handle) == <<1, 2, 9>>

    DataHandle.close(handle)
  end

  test "from_binary replaces the payload and reset empties it" do
    handle = DataHandle.new("replace")

    assert %DataHandle{} = DataHandle.from_binary(handle, <<7, 8, 9>>)
    assert DataHandle.to_binary(handle) == <<7, 8, 9>>

    assert %DataHandle{} = DataHandle.reset(handle)
    assert DataHandle.size(handle) == 0
    assert DataHandle.pos(handle) == 0

    DataHandle.close(handle)
  end

  test "json is compact, UTF-8 and NUL terminated" do
    handle = DataHandle.new("json")

    assert {:ok, written} = DataHandle.write_json(handle, %{"a" => 1, "b" => "中文<>"})
    binary = DataHandle.to_binary(handle)

    assert written == byte_size(binary)
    assert String.ends_with?(binary, <<0>>)
    # Toolchain-wide JSON policy: compact separators, UTF-8 literals (no
    # \uXXXX escapes) and no HTML escaping - the other bindings rely on it.
    assert binary == ~s({"a":1,"b":"中文<>"}) <> <<0>>
    refute String.contains?(binary, "\\u")

    assert {:ok, %{"a" => 1, "b" => "中文<>"}} = DataHandle.read_json(handle)
    # read_json rewinds the cursor, so it can be called twice.
    assert {:ok, _} = DataHandle.read_json(handle)

    DataHandle.close(handle)
  end

  test "read_json reports empty and invalid payloads" do
    empty = DataHandle.new("empty")
    assert {:error, :empty} = DataHandle.read_json(empty)
    DataHandle.close(empty)

    broken = DataHandle.new_filled("broken", "{not json" <> <<0>>)
    assert {:error, {:invalid_json, _}} = DataHandle.read_json(broken)

    assert_raise LingoFuse.Error, fn -> DataHandle.read_json!(broken) end
    DataHandle.close(broken)
  end

  test "a handle created locally has no sender identity" do
    handle = DataHandle.new("identity")

    assert DataHandle.sender_uid(handle) == :binary.copy(<<0>>, 32)
    assert DataHandle.sender_p2p_name(handle) == ""

    DataHandle.close(handle)
  end

  test "permanent handles survive the idle pool and close twice safely" do
    handle = DataHandle.new_permanent("template")
    assert :ok = DataHandle.write_uint32(handle, 42)
    assert DataHandle.to_binary(handle) == <<42, 0, 0, 0>>

    assert :ok = DataHandle.close(handle)
    assert :ok = DataHandle.close(handle)
  end

  test "uid_to_string renders lowercase hex" do
    assert DataHandle.uid_to_string(<<0xAB, 0xCD>>) == "abcd"
  end
end
