defmodule LingoFuse.InteropPythonTest do
  @moduledoc """
  Elixir client <-> Python service.

  The peer (`test/support/py_peer.py`) runs in its own process and uses the
  official Python binding from `py/lingofuse`, so a green run proves that the
  two bindings agree on the binary wire format: little endian fixed width
  integers, NUL terminated strings and the shared JSON policy.
  """

  use ExUnit.Case, async: false

  alias LingoFuse.{DataHandle, Framework}

  # The peer imports the official binding from the sibling `py/` tree. A copy of
  # this directory may not carry that sibling, so skip instead of failing; the
  # rest of the suite still proves the binding on its own.
  if not File.dir?(Path.expand("../../py/lingofuse", __DIR__)) and
       not is_binary(System.get_env("LINGOFUSE_PY_ROOT")) do
    @moduletag skip: "sibling py/lingofuse not found (copied checkout); set LINGOFUSE_PY_ROOT to run this module"
  end

  @address "ipc:py_elixir_interop"
  @peer_app "py_peer"
  @peer_lifetime_seconds 40

  setup_all do
    ready_file = Path.join(temp_dir(), "py_peer_ready.txt")
    File.rm(ready_file)

    script = Path.expand("test/support/py_peer.py")
    python = System.find_executable("python") || System.find_executable("python3")

    if python == nil do
      flunk("no python interpreter in PATH; the Python interop test cannot run")
    end

    port =
      Port.open({:spawn_executable, python}, [
        :binary,
        :exit_status,
        :hide,
        args: [script, @address, ready_file, Integer.to_string(@peer_lifetime_seconds)],
        cd: File.cwd!(),
        env: [{~c"PYTHONIOENCODING", ~c"utf-8"}]
      ])

    {:os_pid, os_pid} = Port.info(port, :os_pid)

    wait_for_file(ready_file, 60_000)

    Framework.reset_prepare()
    {:ok, _tag} = Framework.prepare_client(@address, nil)
    assert Framework.prepare_done() in [:ok, {:error, :already_started}]

    wait_until(fn -> Framework.api?(@peer_app, "add") end, 30_000)

    on_exit(fn ->
      Framework.exit_main_thread()
      Framework.shutdown()
      System.cmd("taskkill", ["/T", "/F", "/PID", Integer.to_string(os_pid)],
        stderr_to_stdout: true
      )
    end)

    {:ok, port: port}
  end

  test "Python answers a binary add call" do
    assert {:ok, 12} = remote_add(5, 7)
    assert {:ok, -294_967_296} = remote_add(2_000_000_000, 2_000_000_000)
  end

  test "the six mixed type echo is byte compatible with Python" do
    request = DataHandle.new("inv_seri")

    :ok = DataHandle.write_uint8(request, 200)
    :ok = DataHandle.write_uint16(request, 0x10)
    :ok = DataHandle.write_uint32(request, 0x2F)
    :ok = DataHandle.write_uint64(request, 0x3F)
    :ok = DataHandle.write_string(request, "hello world")
    :ok = DataHandle.write_single(request, 3.14)

    assert {:ok, result} = Framework.call(@peer_app, request)
    binary = DataHandle.to_binary(result)

    <<f::little-float-32, rest::binary>> = binary
    {text, <<u64::little-unsigned-64, c::little-unsigned-32, w::little-unsigned-16, b::unsigned-8>>} =
      take_cstr(rest)

    assert_in_delta f, 3.14, 1.0e-5
    assert text == "hello world"
    assert u64 == 0x3F
    assert c == 0x2F
    assert w == 0x10
    assert b == 200

    DataHandle.close(request)
  end

  test "JSON written by Elixir is decoded by Python and vice versa" do
    request = DataHandle.new("json_echo")
    assert {:ok, _} = DataHandle.write_json(request, %{"a" => 1, "text" => "中文<>"})

    assert {:ok, result} = Framework.call(@peer_app, request)
    assert {:ok, document} = DataHandle.read_json(result)

    # The marker proves the document was decoded and re-encoded by the peer,
    # not echoed back byte for byte by the transport.
    assert document["peer"] == "python"
    assert document["a"] == 1
    assert document["text"] == "中文<>"

    DataHandle.close(request)
  end

  test "an asynchronous call to Python delivers a result message" do
    request = DataHandle.new("add")
    :ok = DataHandle.write_int32(request, 20)
    :ok = DataHandle.write_int32(request, 22)

    assert {:ok, ref} = Framework.async_call(@peer_app, request)
    assert {:ok, <<42::little-signed-32>>} = Framework.await_async(ref, 15_000)

    DataHandle.close(request)
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  defp remote_add(a, b) do
    request = DataHandle.new("add")

    try do
      :ok = DataHandle.write_int32(request, a)
      :ok = DataHandle.write_int32(request, b)

      case Framework.call(@peer_app, request) do
        {:ok, result} ->
          <<sum::little-signed-32>> = DataHandle.to_binary(result)
          {:ok, sum}

        error ->
          error
      end
    after
      DataHandle.close(request)
    end
  end

  defp take_cstr(binary) do
    case :binary.split(binary, <<0>>) do
      [text, rest] -> {text, rest}
      [text] -> {text, <<>>}
    end
  end

  defp temp_dir do
    dir = Path.expand(Path.join("temp", "interop"))
    File.mkdir_p!(dir)
    dir
  end

  defp wait_for_file(path, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    do_wait_for_file(path, deadline)
  end

  defp do_wait_for_file(path, deadline) do
    cond do
      File.exists?(path) ->
        :ok

      System.monotonic_time(:millisecond) > deadline ->
        flunk("python peer did not report ready within the timeout")

      true ->
        Process.sleep(100)
        do_wait_for_file(path, deadline)
    end
  end

  defp wait_until(fun, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    do_wait_until(fun, deadline)
  end

  defp do_wait_until(fun, deadline) do
    cond do
      fun.() ->
        :ok

      System.monotonic_time(:millisecond) > deadline ->
        flunk("condition did not become true within the timeout")

      true ->
        Process.sleep(200)
        do_wait_until(fun, deadline)
    end
  end
end
