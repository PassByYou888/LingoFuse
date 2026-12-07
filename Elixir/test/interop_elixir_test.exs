defmodule LingoFuse.InteropElixirTest do
  @moduledoc """
  Elixir <-> Elixir over the real transport.

  A second operating system process (`test/support/peer_service.exs`) hosts
  application "elixir_peer"; this test process is a plain client. Both sides
  share only the IPC address and the binary wire format, which is exactly the
  contract the other twenty bindings use - the same payloads work against a
  Python or Pascal node.
  """

  use ExUnit.Case, async: false

  alias LingoFuse.{DataHandle, Framework}

  @address "ipc:elixir_interop"
  @peer_app "elixir_peer"
  @peer_lifetime_seconds 40
  @uid_sink LingoFuse.InteropElixirTest.UidSink

  setup_all do
    ready_file = Path.join(temp_dir(), "peer_ready.txt")
    File.rm(ready_file)

    ebin = Path.dirname(to_string(:code.which(LingoFuse)))
    script = Path.expand("test/support/peer_service.exs")
    elixir = System.find_executable("elixir") || flunk("elixir executable not found in PATH")
    cmd = System.find_executable("cmd") || flunk("cmd.exe not found")

    port =
      Port.open({:spawn_executable, cmd}, [
        :binary,
        :exit_status,
        :hide,
        args: [
          "/c",
          elixir,
          "-pa",
          ebin,
          script,
          @address,
          ready_file,
          Integer.to_string(@peer_lifetime_seconds)
        ],
        cd: File.cwd!()
      ])

    {:os_pid, os_pid} = Port.info(port, :os_pid)

    wait_for_file(ready_file, 60_000)

    # The uid of this node can only be learnt from the other side: this build
    # does not export LF_Get_Self_UID, so the peer calls "identity" and the
    # handler records the caller uid it sees. That is the documented whoami
    # pattern, and it also covers the peer -> Elixir direction.
    {:ok, _sink} = Agent.start_link(fn -> nil end, name: @uid_sink)

    app = LingoFuse.new_app("elixir_client", "identity sink for the peer")

    :ok =
      LingoFuse.handle(
        app,
        "identity",
        fn request ->
          Agent.update(@uid_sink, fn _ -> request.uid end)
          <<1>>
        end,
        identity: true
      )

    Framework.reset_prepare()
    {:ok, _tag} = Framework.prepare_client(@address, app)
    assert Framework.prepare_done() in [:ok, {:error, :already_started}]

    # The mesh broadcasts registrations periodically (about every 3 s), so a
    # freshly announced API is not callable immediately. Waiting for the query
    # to answer removes an entire class of flaky "empty result" failures.
    wait_until(fn -> Framework.api?(@peer_app, "add") end, 30_000)
    wait_until(fn -> Framework.api?(@peer_app, "seq_dump") end, 30_000)
    wait_until(fn -> peer_uid() != nil end, 60_000)

    on_exit(fn ->
      Framework.exit_main_thread()
      Framework.shutdown()
      # The peer stops itself after its lifetime; kill the whole process tree
      # early so a failed assertion does not leave a stray beam.smp behind.
      System.cmd("taskkill", ["/T", "/F", "/PID", Integer.to_string(os_pid)],
        stderr_to_stdout: true
      )
    end)

    {:ok, port: port}
  end

  test "a binary add call crosses the process boundary" do
    assert {:ok, sum} = remote_add(5, 7)
    assert sum == 12

    assert {:ok, wrapped} = remote_add(2_000_000_000, 2_000_000_000)
    # 32 bit wrap-around, identical to the Python and Pascal nodes.
    assert wrapped == 4_000_000_000 - 4_294_967_296
  end

  test "the six mixed type echo survives the round trip" do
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

  test "identity: true reports a 32 byte caller uid" do
    request = DataHandle.new("whoami")

    assert {:ok, result} = Framework.call(@peer_app, request)
    uid = DataHandle.to_binary(result)

    assert byte_size(uid) == 32
    IO.puts("[interop] whoami uid=#{DataHandle.uid_to_string(uid)}")

    DataHandle.close(request)
  end

  test "an asynchronous call delivers its result as a message" do
    request = DataHandle.new("add")
    :ok = DataHandle.write_int32(request, 20)
    :ok = DataHandle.write_int32(request, 22)

    assert {:ok, ref} = Framework.async_call(@peer_app, request)
    assert {:ok, <<42::little-signed-32>>} = Framework.await_async(ref, 10_000)

    DataHandle.close(request)
  end

  test "a call to an unknown application times out instead of hanging" do
    request = DataHandle.new("add")
    :ok = DataHandle.write_int32(request, 1)
    :ok = DataHandle.write_int32(request, 1)

    assert {:error, :timeout} = Framework.call("no_such_application", request, 500)

    DataHandle.close(request)
  end

  test "call_uid routes to the node that owns the uid" do
    # The uid belongs to the peer: it was captured when the peer called the
    # "identity" API of this node (see setup_all).
    uid = peer_uid()
    assert is_binary(uid) and byte_size(uid) == 32
    assert uid != <<0::256>>

    # The uid is only routable once the mesh has published it.
    wait_until(fn -> Framework.uid_api?(uid, "add") end, 30_000)

    request = DataHandle.new("add")
    :ok = DataHandle.write_int32(request, 3)
    :ok = DataHandle.write_int32(request, 4)

    assert {:ok, result} = Framework.call_uid(uid, request)
    assert <<7::little-signed-32>> = DataHandle.to_binary(result)

    DataHandle.close(result)
    DataHandle.close(request)
  end

  test "sequenced notifications keep FIFO order" do
    total = 64
    before = journal_count()

    for value <- 0..(total - 1) do
      handle = DataHandle.new("seq_push")
      :ok = DataHandle.write_uint32(handle, value)
      Framework.notify_sequenced(@peer_app, handle)
      DataHandle.close(handle)
    end

    wait_until(fn -> journal_count() >= before + total end, 30_000)

    {count, values} = journal_dump()
    assert count == before + total
    assert Enum.drop(values, before) == Enum.to_list(0..(total - 1))
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  # The uid the peer reported about itself when it called "identity".
  defp peer_uid do
    case Process.whereis(@uid_sink) do
      nil -> nil
      _pid -> Agent.get(@uid_sink, & &1)
    end
  end

  # "seq_dump" answers <<count::uint32, values::uint32*>>.
  defp journal_dump do
    request = DataHandle.new("seq_dump")

    try do
      {:ok, <<count::little-unsigned-32, rest::binary>>} =
        Framework.call_binary(@peer_app, request, 10_000)

      {count, for(<<value::little-unsigned-32 <- rest>>, do: value)}
    after
      DataHandle.close(request)
    end
  end

  defp journal_count do
    {count, _values} = journal_dump()
    count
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
        flunk("peer process did not report ready within the timeout")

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
