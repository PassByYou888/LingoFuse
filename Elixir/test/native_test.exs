defmodule LingoFuse.NativeTest do
  @moduledoc """
  Checks that the NIF and the native LingoFuse library are both usable.

  These are the pre-conditions every other test relies on: the shared object
  must load, the loader must find `LingoFuse64.dll`, and every required ABI
  symbol must resolve.
  """

  use ExUnit.Case, async: false

  alias LingoFuse.Framework

  test "the shared object reports the platform and the loaded library" do
    assert {:ok, info} = Framework.info()
    assert info.status == :ok
    assert info.platform =~ "Windows"
    assert info.expected_file == "LingoFuse64.dll"
    assert String.ends_with?(String.downcase(info.loaded_path), "lingofuse64.dll")
    assert File.exists?(info.loaded_path)
  end

  test "the last loader error is empty after a successful load" do
    assert LingoFuse.Native.nif_last_error() == ""
  end

  test "ensure_loaded! returns the diagnostics map" do
    info = Framework.ensure_loaded!()
    assert info.status == :ok
  end

  test "the status ring buffer is queryable" do
    # The framework only flushes queued status lines while its main thread is
    # running, so an unprepared process legitimately reports nothing. What
    # must hold in every state is that one read answers a binary or nil, that
    # a drain answers a list, and that the counter is a non negative integer.
    assert is_integer(Framework.status_count())
    assert Framework.status_count() >= 0

    line = Framework.status()
    assert is_nil(line) or is_binary(line)

    assert is_list(Framework.drain_status())
  end
end
