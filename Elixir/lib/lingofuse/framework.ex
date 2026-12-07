defmodule LingoFuse.Framework do
  @moduledoc """
  Process wide operations: network preparation, remote invocation, queries.

  This module mirrors the free functions of the C ABI one to one, with
  Elixir friendly return values. Nothing here is cached or coordinated; each
  call forwards to exactly one native export.

  ## Typical service

      LingoFuse.Framework.reset_prepare()
      {:ok, _tag} = LingoFuse.Framework.prepare_service("ipc:my_app", "ipc:my_app")
      :ok = LingoFuse.Framework.prepare_done()

  ## Typical client

      LingoFuse.Framework.reset_prepare()
      {:ok, _tag} = LingoFuse.Framework.prepare_client("ipc:my_app", app)
      :ok = LingoFuse.Framework.prepare_done()

  ## Timeouts

  `call/3` returns `{:error, :timeout}` when the peer produced no answer.
  LingoFuse signals that with an *empty* handle, not a NULL pointer, so an
  intentionally empty response is indistinguishable from a timeout - check
  your protocol if that matters. Passing `0` as the timeout waits forever,
  which is almost never what a service wants.

  A timeout is also **sticky for that connection**: the native transport sets
  an "one request in flight" flag when a Call is sent and only clears it when
  the response arrives, so after a timeout the remaining requests on the same
  link are queued but never leave. The documented recovery is to rebuild the
  link (`exit_main_thread/0`, `shutdown/0`, `reset_prepare/0`, then
  `prepare_service/2` or `prepare_client/2` and `prepare_done/0`). Treat a
  timeout as "the link is gone", not as "this one request failed".
  """

  alias LingoFuse.{DataHandle, Dispatcher, Error, Native, StatusLog}

  @default_timeout 5_000

  # ---------------------------------------------------------------------------
  # Library state
  # ---------------------------------------------------------------------------

  @doc """
  Returns `{:ok, info_map}` when the native library is usable, otherwise
  `{:error, info_map}`. The map contains `:platform`, `:expected_file` and
  `:loaded_path` for diagnostics.
  """
  def info, do: Native.nif_info()

  @doc """
  Raises unless the native library is loaded. Useful in `setup_all` blocks.
  """
  def ensure_loaded! do
    case Native.nif_info() do
      {:ok, info} ->
        info

      {:error, info} ->
        raise Error,
          reason: :library_load_failed,
          message:
            "LingoFuse native library is not usable on #{info.platform}: " <>
              Native.nif_last_error()
    end
  end

  # ---------------------------------------------------------------------------
  # Network preparation
  # ---------------------------------------------------------------------------

  @doc "Clears the preparation queue (running services are untouched)."
  def reset_prepare, do: Native.reset_prepare()

  @doc """
  Prepares a service listening on `listen_addr` and advertised as `physics_addr`.

  Addresses are either TCP (`"0.0.0.0:9898"`) or IPC (`"ipc:name"`). Returns
  `{:ok, tag}` or `{:error, :duplicate_address}` when the address is already
  queued.
  """
  def prepare_service(listen_addr, physics_addr \\ nil) do
    physics = physics_addr || listen_addr

    case Native.prepare_service(listen_addr, physics) do
      tag when tag >= 0 -> {:ok, tag}
      _ -> {:error, :duplicate_address}
    end
  end

  @doc """
  Prepares a client connected to `physics_addr`, optionally exposing `app`.

  A second client on the same address is rejected unless the
  `Overlap_Connection` option was enabled *before* the call.
  """
  def prepare_client(physics_addr, app \\ nil) do
    app_ref = app && app.ref

    case Native.prepare_client(physics_addr, app_ref || :undefined) do
      tag when tag >= 0 -> {:ok, tag}
      _ -> {:error, :duplicate_address}
    end
  end

  @doc """
  Starts the framework with everything previously prepared.

  Returns `:ok` on the first start and `{:error, :already_started}` on a
  second call without an intervening `shutdown/0`; the framework is running
  in both cases (this is native behaviour, not an error condition).
  """
  def prepare_done do
    if Native.prepare_done(), do: :ok, else: {:error, :already_started}
  end

  @doc """
  Signals the simulated main thread to exit.

  Flushes the data handle pool: every outstanding handle, *including
  permanent ones*, is released. Do not touch a `LingoFuse.DataHandle`
  after this call.
  """
  def exit_main_thread, do: Native.exit_main_thread()

  @doc """
  Full shutdown: unregisters handlers, releases blocked callers and stops
  the native framework. The NIF stays loaded, so a later `prepare_*` cycle
  works, but every handle created before the call is invalid.

  The local handler table is cleared as well, because the native side drops
  every registration here; without that, rebuilding a service would answer
  `{:error, :already_registered}` for each API name it re-registers.
  """
  def shutdown do
    Dispatcher.clear()
    Native.shutdown()
  end

  # ---------------------------------------------------------------------------
  # Remote invocation - application name
  # ---------------------------------------------------------------------------

  @doc """
  Calls `api` on the application `app_name`.

  The API name lives in the payload handle (`DataHandle.new("add")`), which
  is how LingoFuse routes inside an application.

  Returns `{:ok, %DataHandle{}}` or `{:error, :timeout}`.
  """
  def call(app_name, %DataHandle{ref: ref}, timeout \\ @default_timeout) do
    to_result(Native.call(app_name, ref, timeout))
  end

  def call_uid(uid, %DataHandle{ref: ref}, timeout \\ @default_timeout)
      when is_binary(uid) and byte_size(uid) == 32 do
    to_result(Native.uid_call(uid, ref, timeout))
  end

  def call_p2p(group, %DataHandle{ref: ref}, timeout \\ @default_timeout) do
    to_result(Native.p2pname_call(group, ref, timeout))
  end

  @doc "Like `call/3` but returns the raw response binary."
  def call_binary(app_name, %DataHandle{} = handle, timeout \\ @default_timeout) do
    case call(app_name, handle, timeout) do
      {:ok, result} -> {:ok, DataHandle.to_binary(result)}
      error -> error
    end
  end

  @doc """
  Sends a one-way notification. Delivery order is not guaranteed.
  """
  def notify(app_name, %DataHandle{ref: ref}), do: Native.notify(app_name, ref)

  @doc "One-way notification with FIFO ordering per (application, API) pair."
  def notify_sequenced(app_name, %DataHandle{ref: ref}),
    do: Native.sequenced_notify(app_name, ref)

  def notify_uid(uid, %DataHandle{ref: ref}) when is_binary(uid) and byte_size(uid) == 32,
    do: Native.uid_notify(uid, ref)

  def notify_uid_sequenced(uid, %DataHandle{ref: ref})
      when is_binary(uid) and byte_size(uid) == 32,
      do: Native.uid_sequenced_notify(uid, ref)

  def notify_p2p(group, %DataHandle{ref: ref}), do: Native.p2pname_notify(group, ref)

  def notify_p2p_sequenced(group, %DataHandle{ref: ref}),
    do: Native.p2pname_sequenced_notify(group, ref)

  # ---------------------------------------------------------------------------
  # Local execution (no network round trip)
  # ---------------------------------------------------------------------------

  @doc "Invokes a Call API hosted by this process directly."
  def local_call(app, %DataHandle{ref: ref}) do
    to_result(Native.local_call(app.ref, ref))
  end

  @doc "Invokes a Notify API hosted by this process directly."
  def local_notify(app, %DataHandle{ref: ref}), do: Native.local_notify(app.ref, ref)

  # ---------------------------------------------------------------------------
  # Asynchronous invocation
  # ---------------------------------------------------------------------------

  @doc """
  Queues an asynchronous Call and returns `{:ok, ref}`.

  The answer is delivered to `pid` (default: the calling process) as

      {:lf_async_result, ref, {:ok, payload_binary}}
      {:lf_async_result, ref, {:error, :no_result}}

  Options: `:pid`, `:sequenced`.

  Use `await_async/2` to block for the result, or handle the message in a
  `receive` block yourself.
  """
  def async_call(app_name, %DataHandle{ref: ref}, opts \\ []) do
    pid = Keyword.get(opts, :pid, self())
    sequenced = Keyword.get(opts, :sequenced, false)
    Native.async_call(app_name, ref, pid, sequenced)
  end

  def async_call_uid(uid, %DataHandle{ref: ref}, opts \\ []) when byte_size(uid) == 32 do
    pid = Keyword.get(opts, :pid, self())
    sequenced = Keyword.get(opts, :sequenced, false)
    Native.uid_async_call(uid, ref, pid, sequenced)
  end

  def async_call_p2p(group, %DataHandle{ref: ref}, opts \\ []) do
    pid = Keyword.get(opts, :pid, self())
    sequenced = Keyword.get(opts, :sequenced, false)
    Native.p2pname_async_call(group, ref, pid, sequenced)
  end

  @doc "Waits for the result of `async_call/3`."
  def await_async(ref, timeout \\ @default_timeout) do
    receive do
      {:lf_async_result, ^ref, {:ok, payload}} -> {:ok, payload}
      {:lf_async_result, ^ref, {:error, reason}} -> {:error, reason}
    after
      timeout -> {:error, :timeout}
    end
  end

  # ---------------------------------------------------------------------------
  # Queries (eventually consistent, refreshed about every 3 seconds)
  # ---------------------------------------------------------------------------

  def main_thread?, do: Native.check_main_thread()
  def app?(app_name), do: Native.check_app(app_name)
  def api?(app_name, api), do: Native.check_api(app_name, api)

  def uid?(uid) when is_binary(uid), do: Native.check_uid(uid)
  def uid_api?(uid, api) when is_binary(uid), do: Native.check_uid_api(uid, api)

  def p2p?(group), do: Native.check_p2pname(group)
  def p2p_api?(group, api), do: Native.check_p2pname_api(group, api)

  # ---------------------------------------------------------------------------
  # Status and identity
  # ---------------------------------------------------------------------------

  @doc """
  Number of status entries buffered by the framework.

  The ring holds 1000 entries; overflow silently drops the oldest.
  """
  def status_count, do: StatusLog.count()

  @doc """
  Removes and returns the oldest status entry, or `nil` when the queue is empty.

  One entry may contain several newlines; it is returned verbatim. Reading is
  serialised through `LingoFuse.StatusLog` because the native buffer is shared.
  """
  def status, do: StatusLog.next()

  @doc """
  Removes up to `limit` (`1000` by default) status entries, oldest first.
  """
  def drain_status(limit \\ 1_000), do: StatusLog.drain(limit)

  @doc "Appends a line to the framework status log."
  def post_status(text) when is_binary(text), do: StatusLog.post(text)

  @doc """
  This process' 32 byte UID, or `nil` on builds without `LF_Get_Self_UID`.

  The UID is regenerated on every reconnect: never cache it across a link
  loss.
  """
  def self_uid do
    case Native.self_uid() do
      uid when is_binary(uid) -> uid
      _ -> nil
    end
  end

  # ---------------------------------------------------------------------------
  # Internals
  # ---------------------------------------------------------------------------

  defp to_result(ref) when is_reference(ref) do
    case Native.get_size(ref) do
      0 ->
        Native.free_data(ref)
        {:error, :timeout}

      _ ->
        {:ok, %DataHandle{ref: ref, api: "", kind: :auto}}
    end
  end

  defp to_result(_), do: {:error, :timeout}
end
