defmodule LingoFuse.NetworkEvents do
  @moduledoc """
  Turns the native connect/disconnect callbacks into Elixir messages.

  The native framework reports link changes on background threads. This
  GenServer registers itself as the sink and fans the events out to every
  subscriber, so any number of processes can react without racing for the
  single native callback slot.

  Subscribe and then listen for:

      {:lingofuse_network, :connect, "ipc:cross"}
      {:lingofuse_network, :disconnect, "ipc:cross"}

  It also keeps the current set of connected peers, which is handy in tests
  and for health endpoints:

      LingoFuse.NetworkEvents.connected()
      #=> ["ipc:cross"]
  """

  use GenServer

  alias LingoFuse.Native

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  def child_spec(opts) do
    %{
      id: Keyword.get(opts, :name, __MODULE__),
      start: {__MODULE__, :start_link, [opts]},
      type: :worker
    }
  end

  @doc "Subscribes `pid` (default: the caller) to network events."
  def subscribe(pid \\ self()) do
    GenServer.call(__MODULE__, {:subscribe, pid})
  end

  @doc "Removes `pid` from the subscriber list."
  def unsubscribe(pid \\ self()) do
    GenServer.call(__MODULE__, {:unsubscribe, pid})
  end

  @doc "Addresses currently reported as connected."
  def connected, do: GenServer.call(__MODULE__, :connected)

  # ---------------------------------------------------------------------------
  # GenServer callbacks
  # ---------------------------------------------------------------------------

  @impl true
  def init(_opts) do
    # The native layer keeps one callback slot: this process owns it.
    _ = Native.set_network_event(self(), self())
    {:ok, %{subscribers: MapSet.new(), connected: MapSet.new()}}
  end

  @impl true
  def handle_call({:subscribe, pid}, _from, state) do
    {:reply, :ok, %{state | subscribers: MapSet.put(state.subscribers, pid)}}
  end

  def handle_call({:unsubscribe, pid}, _from, state) do
    {:reply, :ok, %{state | subscribers: MapSet.delete(state.subscribers, pid)}}
  end

  def handle_call(:connected, _from, state) do
    {:reply, MapSet.to_list(state.connected), state}
  end

  @impl true
  def handle_info({:lf_connect, addr}, state) do
    broadcast(state, {:lingofuse_network, :connect, addr})
    {:noreply, %{state | connected: MapSet.put(state.connected, addr)}}
  end

  def handle_info({:lf_disconnect, addr}, state) do
    broadcast(state, {:lingofuse_network, :disconnect, addr})
    {:noreply, %{state | connected: MapSet.delete(state.connected, addr)}}
  end

  def handle_info(_other, state), do: {:noreply, state}

  defp broadcast(state, message) do
    Enum.each(state.subscribers, &send(&1, message))
  end
end
