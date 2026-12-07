defmodule LingoFuse.StatusLog do
  @moduledoc """
  Serialised access to the LingoFuse status stream.

  `LF_GetStatus/0` does not return a fresh buffer: it returns a pointer into
  one shared 64 KB static buffer that the *next* call overwrites. The native
  documentation is explicit about the consequence - two threads calling it
  concurrently read each other's lines, and a pointer kept across calls
  dangles. The queue itself is a 1000 entry ring; overflow drops the oldest
  entry silently.

  Every read therefore goes through this process, which makes "fetch one
  line and copy it into a BEAM binary" a single atomic step from the point of
  view of the rest of the system. Writes (`post_status/1`) are plain calls
  and need no serialisation.

  ## Reading

      LingoFuse.StatusLog.post("elixir side: handler started")
      ["elixir side: handler started"] = LingoFuse.StatusLog.drain()

  `next/1` returns `nil` when the queue is empty; `drain/2` empties the queue
  up to `limit` entries and returns them oldest first.

  ## Enabling framework logging

  The library is silent by default (`Quiet` is `True` after load). Turn it on
  *before* `prepare_done/0`, otherwise the startup lines are already gone:

      LingoFuse.Options.put_quiet(false)
      LingoFuse.Options.put_console_output(true)
      LingoFuse.Framework.prepare_done()

  `LingoFuse.Options.put_debug/1` runs a one shot C4 console command (for
  example `"ZNet_Info"`); it only works once the simulated main thread runs.
  """

  use GenServer

  alias LingoFuse.Native

  @default_limit 1_000

  # ---------------------------------------------------------------------------
  # Supervision
  # ---------------------------------------------------------------------------

  def start_link(opts \\ []) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  def child_spec(opts) do
    %{
      id: Keyword.get(opts, :name, __MODULE__),
      start: {__MODULE__, :start_link, [opts]},
      type: :worker
    }
  end

  # ---------------------------------------------------------------------------
  # Public API
  # ---------------------------------------------------------------------------

  @doc """
  Removes and returns the oldest status line, or `nil` when the queue is empty.

  The returned binary is a copy, safe to keep indefinitely.
  """
  def next(server \\ __MODULE__) do
    call(server, :next)
  end

  @doc """
  Removes up to `limit` status lines and returns them oldest first.

  A single status entry may itself contain newlines (the framework embeds
  formatted messages); entries are returned verbatim and *not* split, so the
  list length is the number of consumed ring entries, not the number of
  printed lines.
  """
  def drain(limit \\ @default_limit, server \\ __MODULE__)
      when is_integer(limit) and limit > 0 do
    call(server, {:drain, limit})
  end

  @doc "Number of status entries waiting in the ring buffer."
  def count(server \\ __MODULE__) do
    call(server, :count)
  end

  @doc """
  Appends a line to the framework status stream (native `LF_PostStatus`).

  While the runtime is up the line is handed to its status thread, so a read
  a few milliseconds later is what sees it - poll instead of reading on the
  next line. Before `prepare_done/0` the entry is queued directly and the
  framework adds an explanatory `LF_PostStatus: Main thread not running`
  entry next to it.

  Useful to correlate Elixir side events with framework events when the log
  of a run is collected afterwards.
  """
  def post(text) when is_binary(text), do: Native.post_status(text)

  # ---------------------------------------------------------------------------
  # GenServer callbacks
  # ---------------------------------------------------------------------------

  @impl true
  def init(_opts), do: {:ok, %{}}

  @impl true
  def handle_call(:next, _from, state), do: {:reply, read_one(), state}

  def handle_call(:count, _from, state), do: {:reply, Native.status_count(), state}

  def handle_call({:drain, limit}, _from, state) do
    {:reply, read_many(limit, []), state}
  end

  # ---------------------------------------------------------------------------
  # Internals
  # ---------------------------------------------------------------------------

  # Bare scripts may use the binding without the supervision tree; in that
  # case reading directly is still correct as long as the caller is the only
  # reader, which is the usual situation for a one process demo.
  defp call(server, message) do
    case GenServer.whereis(server) do
      nil -> local(message)
      pid -> GenServer.call(pid, message)
    end
  end

  defp local(:next), do: read_one()
  defp local(:count), do: Native.status_count()
  defp local({:drain, limit}), do: read_many(limit, [])

  defp read_one do
    if Native.status_count() > 0, do: Native.get_status(), else: nil
  end

  defp read_many(0, acc), do: Enum.reverse(acc)

  defp read_many(limit, acc) do
    case read_one() do
      nil ->
        Enum.reverse(acc)

      line ->
        # An empty entry still consumes a ring slot, so it must not stop the
        # loop; it is dropped to keep the result free of noise.
        acc = if line == "", do: acc, else: [line | acc]
        read_many(limit - 1, acc)
    end
  end
end
