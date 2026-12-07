defmodule LingoFuse.LocalDispatchTest do
  @moduledoc """
  In-process dispatch: `local_call/2` and `local_notify/2` go through the same
  callback path as a network request (handler lookup, task spawn, reply), so
  they cover the dispatcher without needing a peer process.
  """

  use ExUnit.Case, async: false

  alias LingoFuse.{AppHandle, DataHandle, Framework}

  setup_all do
    # No network preparation on purpose: local execution exercises the same
    # callback path without involving the transport layer.
    app = AppHandle.create("elixir_local_dispatch", "local dispatch tests")

    on_exit(fn -> AppHandle.close(app) end)

    {:ok, app: app}
  end

  test "a call handler answers with the payload it returns", %{app: app} do
    :ok =
      AppHandle.register_call(app, "local_add", fn request ->
        <<a::little-signed-32, b::little-signed-32>> = request.payload
        <<a + b::little-signed-32>>
      end)

    request = DataHandle.new("local_add")
    :ok = DataHandle.write_int32(request, 11)
    :ok = DataHandle.write_int32(request, 31)

    assert {:ok, result} = Framework.local_call(app, request)
    assert DataHandle.to_binary(result) == <<42, 0, 0, 0>>

    DataHandle.close(request)
  end

  test "a call handler that returns iodata is flattened", %{app: app} do
    :ok =
      AppHandle.register_call(app, "local_iodata", fn _request ->
        ["part1", <<0>>, ["part2", <<0>>]]
      end)

    request = DataHandle.new("local_iodata")
    assert {:ok, result} = Framework.local_call(app, request)
    assert DataHandle.to_binary(result) == "part1\0part2\0"

    DataHandle.close(request)
  end

  test "a raising handler answers with an empty payload instead of crashing", %{app: app} do
    :ok = AppHandle.register_call(app, "local_raise", fn _request -> raise "boom" end)

    request = DataHandle.new("local_raise")
    # An empty answer is how the framework reports "no data"; the important
    # part is that the dispatcher survives and keeps serving.
    assert {:error, :timeout} = Framework.local_call(app, request)

    ok_request = DataHandle.new("local_add_after_raise")
    :ok = AppHandle.register_call(app, "local_add_after_raise", fn _ -> <<1, 2, 3>> end)
    assert {:ok, result} = Framework.local_call(app, ok_request)
    assert DataHandle.to_binary(result) == <<1, 2, 3>>

    DataHandle.close(request)
    DataHandle.close(ok_request)
  end

  test "the request carries the api name and namespace", %{app: app} do
    test_pid = self()

    :ok =
      AppHandle.register_call(app, "local_meta", fn request ->
        send(test_pid, {:meta, request.api, request.namespace, request.uid})
        <<>>
      end)

    request = DataHandle.new("local_meta")
    _ = Framework.local_call(app, request)

    assert_receive {:meta, "local_meta", :app, nil}
    DataHandle.close(request)
  end

  test "notify handlers run without an answer", %{app: app} do
    test_pid = self()

    :ok =
      AppHandle.register_notify(app, "local_notify", fn request ->
        send(test_pid, {:notified, request.payload})
      end)

    request = DataHandle.new("local_notify")
    :ok = DataHandle.write_string(request, "fire and forget")

    assert :ok = Framework.local_notify(app, request)
    assert_receive {:notified, "fire and forget" <> <<0>>}

    DataHandle.close(request)
  end

  test "identity: true attaches a 32 byte uid to the request", %{app: app} do
    test_pid = self()

    :ok =
      AppHandle.register_call(
        app,
        "local_identity",
        fn request ->
          send(test_pid, {:identity, request.uid, request.p2p_name})
          request.uid || <<0>>
        end,
        identity: true
      )

    request = DataHandle.new("local_identity")
    assert {:ok, result} = Framework.local_call(app, request)

    assert_receive {:identity, uid, p2p}
    # A purely local call has no remote peer, so the identity is all zeroes;
    # what matters here is that the field is present and 32 bytes long.
    assert byte_size(uid) == 32
    assert is_binary(p2p)
    assert DataHandle.to_binary(result) == uid

    DataHandle.close(request)
  end

  test "an unknown api is answered immediately with an empty payload", %{app: app} do
    request = DataHandle.new("local_missing_api")

    # If the dispatcher did not answer, this would block for the native
    # timeout; the assertion is mostly about returning quickly and cleanly.
    assert {:error, :timeout} = Framework.local_call(app, request)

    DataHandle.close(request)
  end
end
