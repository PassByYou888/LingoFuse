defmodule LingoFuse.LifecycleTest do
  @moduledoc """
  Link lifecycle: prepare, tear down, rebuild.

  A LingoFuse timeout is not "one request failed", it is "this link is gone":
  the transport keeps a one-request-in-flight flag that only the response
  clears, so the documented recovery is a full rebuild. This test performs
  exactly that rebuild and pins down the two properties the binding must
  guarantee around it:

    * handles from the previous generation are rejected instead of touching
      memory the framework already flushed,
    * handles created after the rebuild work normally.
  """

  use ExUnit.Case, async: false

  alias LingoFuse.{AppHandle, DataHandle, Framework}

  @address "ipc:elixir_lifecycle"
  @app_name "lifecycle_node"

  test "the documented rebuild revives a link and invalidates old handles" do
    # The native library owns OS threads. Leaving a mesh running when the VM
    # halts (which is what `mix test` does) crashes the process during
    # teardown, because those threads outlive the memory they point at. Every
    # scenario that calls prepare_done/0 must therefore shut down, exactly as
    # the documentation prescribes.
    on_exit(fn ->
      Framework.exit_main_thread()
      Framework.shutdown()
    end)

    first_app = boot()

    assert {:ok, <<9, 9>>} = local_echo(first_app, <<9, 9>>)

    stale_data = DataHandle.new("echo")
    # write/2 answers the number of bytes appended, not :ok.
    assert DataHandle.write(stale_data, <<1>>) == 1

    Framework.exit_main_thread()
    Framework.shutdown()

    # Generation check: the native pool was flushed, so the resource must not
    # be handed to the library again - a double free would corrupt the pool.
    assert_raise ArgumentError, fn -> DataHandle.write(stale_data, <<2>>) end
    assert :ok = DataHandle.close(stale_data)
    assert :ok = AppHandle.close(first_app)

    # Rebuild, exactly as the reconnect documentation describes.
    Framework.reset_prepare()
    second_app = boot()
    assert {:ok, <<7, 7, 7>>} = local_echo(second_app, <<7, 7, 7>>)

    # The new generation answers calls through the normal entry point too.
    request = DataHandle.new("echo")
    assert DataHandle.write(request, <<4, 2>>) == 2

    assert {:ok, response} = Framework.call(@app_name, request, 5_000)
    assert <<4, 2>> = DataHandle.to_binary(response)

    DataHandle.close(response)
    DataHandle.close(request)
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  defp boot do
    app = LingoFuse.new_app(@app_name, "lifecycle probe")
    :ok = LingoFuse.handle(app, "echo", fn request -> request.payload end)

    {:ok, _tag} = Framework.prepare_service(@address, @address)
    {:ok, _tag} = Framework.prepare_client(@address, app)
    assert Framework.prepare_done() in [:ok, {:error, :already_started}]

    wait_until(fn -> Framework.api?(@app_name, "echo") end, 30_000)
    app
  end

  defp local_echo(app, payload) do
    request = DataHandle.new("echo")

    try do
      assert DataHandle.write(request, payload) == byte_size(payload)

      case Framework.local_call(app, request) do
        {:ok, response} ->
          binary = DataHandle.to_binary(response)
          DataHandle.close(response)
          {:ok, binary}

        error ->
          error
      end
    after
      DataHandle.close(request)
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
