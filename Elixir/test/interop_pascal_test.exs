defmodule LingoFuse.InteropPascalTest do
  @moduledoc """
  Elixir client <-> Pascal (FPC/Lazarus) service.

  The peer is a plain console program (`test/support/pascal/lf_peer.pas`,
  built through its `.lpi` with `lazbuild`) that calls `LingoFuse64.dll`
  through exactly the declarations `Z.LingoFuse_Export.pas` publishes. A
  green run therefore proves Delphi/Lazarus interoperability, not just
  "some other process answered".

  The build output and the staged native DLLs live in `temp/pascal/`; nothing
  is written outside the Elixir binding tree.
  """

  use ExUnit.Case, async: false

  alias LingoFuse.{DataHandle, Framework}

  @address "ipc:pas_elixir_interop"
  @peer_app "pas_peer"
  @peer_lifetime_seconds 40

  setup_all do
    build_peer!()

    ready_file = Path.join([temp_dir(), "pas_peer_ready.txt"])
    File.rm(ready_file)

    exe = Path.expand(Path.join([temp_dir(), "bin", "lf_peer.exe"]))

    port =
      Port.open({:spawn_executable, exe}, [
        :binary,
        :exit_status,
        :hide,
        args: [@address, ready_file, Integer.to_string(@peer_lifetime_seconds)],
        cd: Path.dirname(exe)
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

  test "Pascal answers a binary add call" do
    assert {:ok, 12} = remote_add(5, 7)
    assert {:ok, -294_967_296} = remote_add(2_000_000_000, 2_000_000_000)
  end

  test "the six mixed type echo matches the Pascal writer layout" do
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

  # ---------------------------------------------------------------------------
  # Build and process plumbing
  # ---------------------------------------------------------------------------

  # Compiles the peer with lazbuild (the .lpi carries relative output paths)
  # and stages the native DLLs next to the executable, which is where the
  # Windows loader looks first.
  defp build_peer! do
    bin_dir = Path.join(temp_dir(), "bin")
    File.mkdir_p!(bin_dir)

    exe = Path.join(bin_dir, "lf_peer.exe")
    source = Path.expand("test/support/pascal/lf_peer.pas")
    lpi = Path.expand("test/support/pascal/lf_peer.lpi")

    stale? =
      not File.exists?(exe) or
        File.stat!(source).mtime > File.stat!(exe).mtime

    if stale? do
      lazbuild = System.find_executable("lazbuild") || flunk("lazbuild not found in PATH")

      {output, status} =
        System.cmd(lazbuild, ["--build-all", "--no-write-project", lpi],
          stderr_to_stdout: true,
          cd: File.cwd!()
        )

      unless status == 0 and File.exists?(exe) do
        flunk("lazbuild failed:\n#{output}")
      end
    end

    stage_dlls(bin_dir)
    :ok
  end

  defp stage_dlls(bin_dir) do
    source_dir = Path.expand("../Binary", File.cwd!())

    for name <- ["LingoFuse64.dll", "z_ipc_64.dll", "mimalloc64.dll", "mimalloc-redirect.dll"] do
      from = Path.join(source_dir, name)
      to = Path.join(bin_dir, name)

      if File.exists?(from) and not File.exists?(to) do
        File.copy!(from, to)
      end
    end
  end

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

  defp temp_dir, do: Path.expand(Path.join("temp", "pascal"))

  defp wait_for_file(path, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    do_wait_for_file(path, deadline)
  end

  defp do_wait_for_file(path, deadline) do
    cond do
      File.exists?(path) ->
        :ok

      System.monotonic_time(:millisecond) > deadline ->
        flunk("pascal peer did not report ready within the timeout")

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
