defmodule LingoFuse.DiagnosticsTest do
  @moduledoc """
  Diagnostics surface: the native status ring, the serialising reader, the
  logger bridge and the option round trip.

  Two behaviours of the running framework shape every assertion here:

    * `LF_PostStatus` and `LF_SetOption` are handed to the simulated main
      thread, so their effect is visible a moment later, not on the next line.
    * the status ring also receives framework lines of its own, so tests filter
      by their own marker instead of asserting an exact ring content.

  Both are properties of the native library, not of this binding; the tests
  poll instead of assuming synchronism.
  """

  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  require Logger

  alias LingoFuse.{Framework, LogBridge, Options, StatusLog}

  @address "ipc:elixir_diagnostics"

  setup_all do
    # Do not wait for a client that will never connect.
    :ok = Options.put_wait_connection_ready_ok(false)

    Framework.reset_prepare()
    {:ok, _tag} = Framework.prepare_service(@address, @address)
    assert Framework.prepare_done() in [:ok, {:error, :already_started}]

    on_exit(fn ->
      Framework.exit_main_thread()
      Framework.shutdown()
    end)

    :ok
  end

  setup do
    StatusLog.drain()
    :ok
  end

  # ---------------------------------------------------------------------------
  # Status ring
  # ---------------------------------------------------------------------------

  test "an entry is read back as its own copy and in posting order" do
    :ok = Framework.post_status("diag-copy: first")
    :ok = Framework.post_status("diag-copy: second")

    lines = await_drain(fn lines -> Enum.count(lines, &String.starts_with?(&1, "diag-copy:")) >= 2 end)
    ours = Enum.filter(lines, &String.starts_with?(&1, "diag-copy:"))

    assert ours == ["diag-copy: first", "diag-copy: second"]

    # The binaries stay valid after the shared native buffer has been reused.
    [first | _] = ours
    _ = Framework.drain_status()
    assert first == "diag-copy: first"
  end

  test "drain honours its limit and leaves the rest queued" do
    for index <- 1..5, do: Framework.post_status("diag-limit: #{index}")

    assert await(fn -> StatusLog.count() >= 5 end)

    two = Framework.drain_status(2)
    assert length(two) == 2

    rest = await_drain(fn lines -> Enum.count(lines, &String.starts_with?(&1, "diag-limit:")) >= 3 end)

    seen = Enum.filter(two ++ rest, &String.starts_with?(&1, "diag-limit:"))
    assert seen == for(index <- 1..5, do: "diag-limit: #{index}")
  end

  # ---------------------------------------------------------------------------
  # Option round trip
  # ---------------------------------------------------------------------------

  test "booleans and integers survive the option round trip" do
    original_quiet = Options.quiet?()
    original_timeout = Options.wait_connection_timeout()

    try do
      # The library loads quiet: this is the switch that turns logging on.
      assert original_quiet == true

      :ok = Options.put_quiet(false)
      assert await(fn -> Options.quiet?() == false end)

      :ok = Options.put_quiet(true)
      assert await(fn -> Options.quiet?() == true end)

      :ok = Options.put_wait_connection_timeout(1_234)
      assert await(fn -> Options.wait_connection_timeout() == 1_234 end)
    after
      Options.put_quiet(original_quiet)
      Options.put_wait_connection_timeout(original_timeout)
    end
  end

  # ---------------------------------------------------------------------------
  # Logger bridge
  # ---------------------------------------------------------------------------

  test "attach copies elixir log events into the native ring" do
    assert :ok = LogBridge.attach(level: :info, prefix: "bridge: ")
    assert LogBridge.attached?()

    try do
      # :warning is above every default primary level, so the event reliably
      # reaches the handler regardless of the host configuration.
      Logger.warning("diagnostics marker alpha")

      lines = await_drain(fn lines -> Enum.any?(lines, &String.contains?(&1, "diagnostics marker alpha")) end)

      assert Enum.any?(lines, &String.contains?(&1, "bridge: "))
    after
      assert :ok = LogBridge.detach()
    end

    refute LogBridge.attached?()
  end

  test "attach twice is reported instead of silently ignored" do
    assert :ok = LogBridge.attach()

    try do
      assert {:error, :already_attached} = LogBridge.attach()
    after
      LogBridge.detach()
    end
  end

  test "pump forwards native lines through the elixir logger" do
    :ok = Framework.post_status("diag-pump: native line")
    assert await(fn -> StatusLog.count() >= 1 end)

    output =
      capture_log(fn ->
        assert {:ok, count} = LogBridge.pump(prefix: "lf: ")
        assert count >= 1
      end)

    assert output =~ "lf: diag-pump: native line"
  end

  test "long messages are truncated before they reach the ring" do
    assert :ok = LogBridge.attach(level: :info, prefix: "", max_bytes: 64)

    try do
      Logger.warning("diag-truncate: " <> String.duplicate("x", 500))

      lines = await_drain(fn lines -> Enum.any?(lines, &String.ends_with?(&1, "...(truncated)")) end)
      [line | _] = Enum.filter(lines, &String.ends_with?(&1, "...(truncated)"))

      assert byte_size(line) < 100
      assert String.starts_with?(line, "diag-truncate: ")
    after
      LogBridge.detach()
    end
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  # Drains the ring repeatedly, keeping every entry, until `predicate` holds
  # for the accumulated list.
  defp await_drain(predicate, timeout \\ 5_000) do
    deadline = System.monotonic_time(:millisecond) + timeout
    do_await_drain(predicate, deadline, [])
  end

  defp do_await_drain(predicate, deadline, acc) do
    acc = acc ++ StatusLog.drain(200)

    cond do
      predicate.(acc) ->
        acc

      System.monotonic_time(:millisecond) > deadline ->
        flunk("status ring never satisfied the condition; saw: #{inspect(acc)}")

      true ->
        Process.sleep(20)
        do_await_drain(predicate, deadline, acc)
    end
  end

  defp await(predicate, timeout \\ 5_000) do
    deadline = System.monotonic_time(:millisecond) + timeout
    do_await(predicate, deadline)
  end

  defp do_await(predicate, deadline) do
    cond do
      predicate.() ->
        true

      System.monotonic_time(:millisecond) > deadline ->
        flunk("condition did not become true within the timeout")

      true ->
        Process.sleep(20)
        do_await(predicate, deadline)
    end
  end
end
