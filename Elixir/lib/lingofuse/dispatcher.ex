defmodule LingoFuse.Dispatcher do
  @moduledoc """
  Routes inbound LingoFuse traffic to Elixir handler functions.

  LingoFuse invokes registered handlers on its own worker threads, which
  must never touch BEAM terms directly. The NIF therefore converts every
  request into a message and sends it here:

      {:lf_call,       ref, api, payload}          app bound Call
      {:lf_call,       ref, api, payload, ident}   ... with sender identity
      {:lf_p2p_call,   ref, api, payload}          process wide Call
      {:lf_notify,     api, payload}               app bound Notify
      {:lf_p2p_notify, api, payload}               process wide Notify

  This GenServer owns the handler table and starts one short lived task per
  request, so handlers run concurrently and a slow handler never blocks the
  router itself.

  ## What "concurrent" costs you

  The native side guarantees FIFO *delivery* per `(application, API)` for the
  `sequenced_*` family, but the ABI callback carries no "sequenced" flag, so
  this router cannot tell a sequenced request from a plain one. Once the NIF
  hands a request over as a message and a task picks it up, **execution order
  is no longer guaranteed** - two tasks may finish out of order.

  Register an API with `ordered: true` when the ordering matters: its
  handlers then run inside this router process, one at a time, in message
  arrival order. The trade-off is explicit - ordered handlers share the
  router mailbox, so a slow ordered handler delays every other ordered API
  (plain, non ordered APIs keep running in their own tasks).

  ## A call handler blocks a native worker thread

  The NIF answers a Call by leaving the native worker thread parked until the
  BEAM side replies (or the sync timeout expires, 30 s by default). That is
  what makes deferred answers possible at all, and it means a handler that
  hangs costs one native worker thread. Do not park a handler on an event
  that only this process could produce - most importantly, do not `receive`
  inside a handler waiting for another request that the same router has to
  dispatch.

  Calling `LingoFuse.Framework.call/3` from a handler is safe (the handler
  runs in its own BEAM process, never on the native worker thread). Mutual
  recursion - A calls B while B waits for A - still deadlocks by design, not
  because of this binding: each side parks one worker thread per pending
  answer.

  ## Registration is serialised here

  `register_call/4` and friends run the native registration *inside* this
  process, which makes name collisions deterministic and lets the handler
  table and the native table stay in step.
  """

  use GenServer

  require Logger

  alias LingoFuse.{Native, Request}

  @type server :: GenServer.server()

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
  # Registration API
  # ---------------------------------------------------------------------------

  @doc """
  Registers an app bound Call API.

  Options:

    * `:reply` - `true` (default) lets the handler return a response;
      `false` turns the Call into a fire-and-forget notification with an
      empty answer. `:sync` is accepted as a deprecated alias of `:reply` -
      it has nothing to do with the native "sync callback" concept, which
      this binding never uses.
    * `:ordered` - `true` runs this API's handlers inside the router, in
      arrival order (see the module documentation). Default `false`.
    * `:identity` - `true` injects the sender UID and P2P name into the
      `LingoFuse.Request`. The identity only exists for requests that arrived
      over the transport; `local_call/2` and `local_notify/2` inject nothing,
      so `request.uid` is all zero there.
    * `:description` - free form text published with the registration.
  """
  def register_call(app, api, handler, opts \\ []) do
    register_call(__MODULE__, app, api, handler, opts)
  end

  def register_call(server, app, api, handler, opts) do
    GenServer.call(server, {:register, :call, :app, app, api, handler, opts}, 15_000)
  end

  @doc "Registers an app bound Notify API. See `register_call/4` for options."
  def register_notify(app, api, handler, opts \\ []) do
    register_notify(__MODULE__, app, api, handler, opts)
  end

  def register_notify(server, app, api, handler, opts) do
    GenServer.call(server, {:register, :notify, :app, app, api, handler, opts}, 15_000)
  end

  @doc "Registers a process wide (P2P namespace) Call API."
  def register_p2p_call(api, handler, opts \\ []) do
    register_p2p_call(__MODULE__, api, handler, opts)
  end

  def register_p2p_call(server, api, handler, opts) do
    GenServer.call(server, {:register, :call, :p2p, nil, api, handler, opts}, 15_000)
  end

  @doc "Registers a process wide (P2P namespace) Notify API."
  def register_p2p_notify(api, handler, opts \\ []) do
    register_p2p_notify(__MODULE__, api, handler, opts)
  end

  def register_p2p_notify(server, api, handler, opts) do
    GenServer.call(server, {:register, :notify, :p2p, nil, api, handler, opts}, 15_000)
  end

  @doc "Removes an app bound API from both the native and the local table."
  def unregister(app, api) do
    unregister(__MODULE__, app, api)
  end

  def unregister(server, app, api) do
    GenServer.call(server, {:unregister, :app, app, api})
  end

  @doc "Removes a process wide API from both the native and the local table."
  def unregister_p2p(api) do
    unregister_p2p(__MODULE__, api)
  end

  def unregister_p2p(server, api) do
    GenServer.call(server, {:unregister, :p2p, nil, api})
  end

  @doc "Returns the APIs currently served by this dispatcher."
  def handlers(server \\ __MODULE__) do
    GenServer.call(server, :handlers)
  end

  @doc """
  Forgets every registered handler without touching the native side.

  `LingoFuse.Framework.shutdown/0` calls this: the framework drops all native
  registrations, so keeping the local table would make the documented rebuild
  fail with `{:error, :already_registered}` for every API name.
  """
  def clear(server \\ __MODULE__) do
    case GenServer.whereis(server) do
      nil -> :ok
      pid -> GenServer.call(pid, :clear)
    end
  end

  # ---------------------------------------------------------------------------
  # GenServer callbacks
  # ---------------------------------------------------------------------------

  @impl true
  def init(opts) do
    task_sup = Keyword.get(opts, :task_supervisor, LingoFuse.TaskSupervisor)
    {:ok, %{handlers: %{}, task_sup: task_sup}}
  end

  @impl true
  def handle_call({:register, kind, ns, app, api, handler, opts}, _from, state) do
    if Map.has_key?(state.handlers, {ns, api}) do
      {:reply, {:error, :already_registered}, state}
    else
      case native_register(kind, ns, app, api, opts) do
        :ok ->
          entry = %{fun: handler, ordered: Keyword.get(opts, :ordered, false)}
          {:reply, :ok, put_in(state.handlers[{ns, api}], entry)}

        {:error, reason} ->
          {:reply, {:error, reason}, state}
      end
    end
  end

  def handle_call({:unregister, ns, app, api}, _from, state) do
    result =
      case ns do
        :app -> Native.unregister(app.ref, api)
        :p2p -> Native.unregister_p2p(api)
      end

    {:reply, result, %{state | handlers: Map.delete(state.handlers, {ns, api})}}
  end

  def handle_call(:handlers, _from, state) do
    {:reply, Map.keys(state.handlers), state}
  end

  def handle_call(:clear, _from, state) do
    {:reply, :ok, %{state | handlers: %{}}}
  end

  @impl true
  def handle_info({:lf_call, ref, api, payload}, state) do
    dispatch(state, :app, :call, ref, api, payload, nil)
    {:noreply, state}
  end

  def handle_info({:lf_call, ref, api, payload, ident}, state) do
    dispatch(state, :app, :call, ref, api, payload, ident)
    {:noreply, state}
  end

  def handle_info({:lf_p2p_call, ref, api, payload}, state) do
    dispatch(state, :p2p, :call, ref, api, payload, nil)
    {:noreply, state}
  end

  def handle_info({:lf_p2p_call, ref, api, payload, ident}, state) do
    dispatch(state, :p2p, :call, ref, api, payload, ident)
    {:noreply, state}
  end

  def handle_info({:lf_notify, api, payload}, state) do
    dispatch(state, :app, :notify, nil, api, payload, nil)
    {:noreply, state}
  end

  def handle_info({:lf_notify, api, payload, ident}, state) do
    dispatch(state, :app, :notify, nil, api, payload, ident)
    {:noreply, state}
  end

  def handle_info({:lf_p2p_notify, api, payload}, state) do
    dispatch(state, :p2p, :notify, nil, api, payload, nil)
    {:noreply, state}
  end

  def handle_info({:lf_p2p_notify, api, payload, ident}, state) do
    dispatch(state, :p2p, :notify, nil, api, payload, ident)
    {:noreply, state}
  end

  def handle_info(other, state) do
    Logger.debug("LingoFuse.Dispatcher ignored #{inspect(other)}")
    {:noreply, state}
  end

  # ---------------------------------------------------------------------------
  # Internals
  # ---------------------------------------------------------------------------

  defp native_register(kind, ns, app, api, opts) do
    # `:sync` is kept as a deprecated alias so existing code keeps working;
    # `:reply` is the name that matches the actual behaviour.
    reply = Keyword.get(opts, :reply, Keyword.get(opts, :sync, true))
    identity = Keyword.get(opts, :identity, false)
    description = Keyword.get(opts, :description, "")

    result =
      case {kind, ns} do
        {:call, :app} -> Native.register_call(app.ref, api, description, self(), reply, identity)
        {:notify, :app} -> Native.register_notify(app.ref, api, description, self(), identity)
        {:call, :p2p} -> Native.register_p2p_call(api, description, self(), reply, identity)
        {:notify, :p2p} -> Native.register_p2p_notify(api, description, self(), identity)
      end

    case result do
      :ok -> :ok
      {:error, reason} -> {:error, reason}
      other -> {:error, other}
    end
  end

  defp dispatch(state, ns, kind, ref, api, payload, ident) do
    request = %Request{
      api: api,
      namespace: ns,
      payload: payload,
      uid: ident && ident.uid,
      p2p_name: ident && ident.p2p_name
    }

    case Map.fetch(state.handlers, {ns, api}) do
      {:ok, %{fun: handler} = entry} ->
        if entry.ordered do
          # Ordered APIs run in the router itself so that message arrival
          # order becomes execution order (see the module documentation).
          run_inline(kind, handler, request, ref)
        else
          run_concurrent(state, kind, handler, request, ref)
        end

      :error ->
        # Unknown API: answer immediately so the peer does not wait for the
        # full timeout. An empty response is how LingoFuse reports "no data".
        Logger.warning("no handler for #{inspect({ns, api})}, answering empty")
        if is_integer(ref) and ref > 0, do: Native.reply(ref, <<>>)
    end
  end

  defp run_inline(:call, handler, request, ref) do
    payload = invoke_call(handler, request)
    if is_integer(ref) and ref > 0, do: Native.reply(ref, payload)
  end

  defp run_inline(:notify, handler, request, _ref), do: invoke_notify(handler, request)

  defp run_concurrent(state, kind, handler, request, ref) do
    spawn_task(state, fn ->
      case kind do
        :call ->
          payload = invoke_call(handler, request)
          # A zero ref means the API was registered with reply: false; there
          # is nothing waiting for an answer in that case.
          if is_integer(ref) and ref > 0, do: Native.reply(ref, payload)

        :notify ->
          invoke_notify(handler, request)
      end
    end)
  end

  defp invoke_call(handler, request) do
    reply =
      try do
        handler.(request)
      rescue
        error ->
          Logger.error(
            "handler for #{inspect(request.api)} raised: " <>
              Exception.format(:error, error, __STACKTRACE__)
          )

          <<>>
      catch
        kind, reason ->
          Logger.error("handler for #{inspect(request.api)} threw #{inspect({kind, reason})}")
          <<>>
      end

    to_payload(reply)
  end

  defp invoke_notify(handler, request) do
    try do
      handler.(request)
    rescue
      error ->
        Logger.error(
          "notify handler for #{inspect(request.api)} raised: " <>
            Exception.format(:error, error, __STACKTRACE__)
        )
    catch
      kind, reason ->
        Logger.error("notify handler for #{inspect(request.api)} threw #{inspect({kind, reason})}")
    end

    :ok
  end

  defp spawn_task(%{task_sup: sup}, fun) do
    case Task.Supervisor.start_child(sup, fun) do
      {:ok, _pid} -> :ok
      # The supervisor may not be running (for example in a bare script);
      # falling back to a plain process keeps the handler reachable.
      _ -> spawn_one(fun)
    end
  end

  defp spawn_one(fun) do
    spawn(fn -> fun.() end)
    :ok
  end

  defp to_payload(nil), do: <<>>
  defp to_payload(bin) when is_binary(bin), do: bin

  defp to_payload(iodata) do
    IO.iodata_to_binary(iodata)
  rescue
    _ -> <<>>
  end
end
