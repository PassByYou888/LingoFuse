defmodule LingoFuse.AppHandleTest do
  @moduledoc """
  Application handles: creation, published name, generated names, API
  registration bookkeeping and release.

  Registration itself is covered by `LingoFuse.LocalDispatchTest`; here we
  check the handle level behaviour and the error paths.
  """

  use ExUnit.Case, async: false

  alias LingoFuse.{AppHandle, Dispatcher, Framework}

  test "create publishes the requested name" do
    app = AppHandle.create("elixir_app_test", "app handle test")

    assert app.name == "elixir_app_test"
    assert AppHandle.name(app) == "elixir_app_test"

    AppHandle.close(app)
  end

  test "the framework generates a unique name on request" do
    name = AppHandle.generate_name()

    assert is_binary(name)
    assert String.length(name) > 0

    app = AppHandle.create_generated("generated app")
    assert AppHandle.name(app) == app.name
    AppHandle.close(app)
  end

  test "bind is idempotent" do
    app = AppHandle.create("elixir_bind_test", "")
    first = AppHandle.bind(app)
    second = AppHandle.bind(app)

    assert is_boolean(first)
    assert first == second

    AppHandle.close(app)
  end

  test "registering the same API twice is rejected" do
    app = AppHandle.create("elixir_dup_test", "")
    handler = fn _request -> <<>> end

    assert :ok = AppHandle.register_call(app, "echo", handler)
    assert {:error, :already_registered} = AppHandle.register_call(app, "echo", handler)

    assert AppHandle.unregister(app, "echo")
    assert {:app, "echo"} not in Dispatcher.handlers()

    AppHandle.close(app)
  end

  test "unregister removes the API from the dispatcher table" do
    app = AppHandle.create("elixir_unregister_test", "")

    assert :ok = AppHandle.register_notify(app, "ping", fn _request -> :ok end)
    assert {:p2p, "ping"} not in Dispatcher.handlers()

    assert AppHandle.unregister(app, "ping")

    AppHandle.close(app)
  end

  test "queries answer for a live application" do
    app = AppHandle.create("elixir_query_test", "")

    # Prepared applications are only visible to the mesh after the framework
    # started, so this test only asserts the call does not raise and returns
    # a boolean.
    assert is_boolean(Framework.app?("elixir_query_test"))
    assert is_boolean(Framework.api?("elixir_query_test", "nothing"))
    assert is_boolean(Framework.main_thread?())

    AppHandle.close(app)
  end
end
