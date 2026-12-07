defmodule LingoFuse.Options do
  @moduledoc """
  Typed access to the runtime options of the native framework.

  The ABI exposes a string keyed `LF_SetOption/2` / `LF_GetOption/1` pair.
  This module names the keys, converts booleans and integers, and
  documents the effect of each option. Unknown keys are ignored by the
  native layer - a typo is therefore silent at the ABI level, which is why
  the named helpers below are preferred.

  Key lookup is ASCII case insensitive (`TLF_String.Same` lower cases both
  sides), and several historical spellings are accepted per key. The
  canonical spelling is used here.

  `LF_GetOption` answers from a short lived native buffer that is released a
  few seconds later; every getter here copies the text before returning, so
  the returned binary never dangles.

  ## Options that matter most

  | key | default | effect |
  | --- | --- | --- |
  | `Overlap_Connection` | false | allow several clients to the same address |
  | `Wait_Connection_ReadyOk` | true | `prepare_done/0` waits for clients |
  | `Wait_Connection_Timeout` | 30000 | how long `prepare_done/0` waits (ms) |
  | `Quiet` | true | when true, framework debug logging is suppressed |
  | `ConsoleOutput` | true | write framework status lines to stdout |
  | `Fixed_Sequenced_Time` | 20000 | sticky affinity window for P2P groups (ms) |
  | `P2P_Name` | empty | join a P2P group (see `LingoFuse.Framework.call_p2p/3`) |
  | `DataHandle_Idle_Timeout` | 600000 | idle pool reclamation (ms) |
  | `IPC_Serv_ThreadCount` | auto | IPC listener worker count |

  Note the inverted sense of `Quiet`: the library loads with logging **off**,
  so `put_quiet(false)` is what turns `[LF-DEBUG]` lines on. Both switches are
  independent: `ConsoleOutput` never forces `Quiet` to false and vice versa.

  Booleans accept `true`/`false` here; on the wire they become
  `"True"`/`"False"`, which is what every other binding sends.

  ## Application is asynchronous once the runtime runs

  `LF_SetOption` executes inline only while the simulated main thread is
  inactive. After `prepare_done/0` it posts the change to that thread, so the
  getter still reports the old value on the very next line. Poll the getter
  (or simply set options before `prepare_done/0`, which is what the startup
  order recommends anyway) instead of assuming synchronism.
  """

  alias LingoFuse.Native

  # ---------------------------------------------------------------------------
  # Generic access
  # ---------------------------------------------------------------------------

  @doc "Sets a raw string option. Prefer the named helpers below."
  def set(key, value) when is_binary(key) and is_binary(value), do: Native.set_option(key, value)

  @doc "Reads a raw string option (empty string when unknown)."
  def get(key) when is_binary(key), do: Native.get_option(key)

  # ---------------------------------------------------------------------------
  # Booleans
  # ---------------------------------------------------------------------------

  def put_boolean(key, value) when is_boolean(value) do
    set(key, if(value, do: "True", else: "False"))
  end

  def get_boolean(key) do
    case get(key) |> String.downcase() do
      "true" -> true
      "1" -> true
      "yes" -> true
      _ -> false
    end
  end

  def put_integer(key, value) when is_integer(value), do: set(key, Integer.to_string(value))

  def get_integer(key) do
    case Integer.parse(get(key)) do
      {value, _} -> value
      :error -> 0
    end
  end

  # ---------------------------------------------------------------------------
  # Named helpers
  # ---------------------------------------------------------------------------

  def put_overlap_connection(value), do: put_boolean("Overlap_Connection", value)
  def overlap_connection?, do: get_boolean("Overlap_Connection")

  def put_wait_connection_ready_ok(value), do: put_boolean("Wait_Connection_ReadyOk", value)
  def wait_connection_ready_ok?, do: get_boolean("Wait_Connection_ReadyOk")

  def put_wait_connection_timeout(ms), do: put_integer("Wait_Connection_Timeout", ms)
  def wait_connection_timeout, do: get_integer("Wait_Connection_Timeout")

  @doc """
  Toggles framework debug logging. The library starts quiet (`true`), so pass
  `false` to actually see `[LF-DEBUG]` lines in the status ring.
  """
  def put_quiet(value), do: put_boolean("Quiet", value)
  def quiet?, do: get_boolean("Quiet")

  @doc "Toggles console echo of framework status lines (on by default)."
  def put_console_output(value), do: put_boolean("ConsoleOutput", value)
  def console_output?, do: get_boolean("ConsoleOutput")

  def put_show_thread_id(value), do: put_boolean("ShowThreadID", value)
  def show_thread_id?, do: get_boolean("ShowThreadID")

  @doc """
  Runs a one shot C4 console command, for example `"ZNet_Info"`.

  The command only executes once the simulated main thread is running, i.e.
  after `prepare_done/0`. The option is write only: reading it back reports
  that it has no value.
  """
  def put_debug(value) when is_binary(value), do: set("debug", value)
  def debug, do: get("debug")

  def put_password(value) when is_binary(value), do: set("password", value)
  def password, do: get("password")

  @doc "Joins a P2P group; peers address the group by this name."
  def put_p2p_name(value) when is_binary(value), do: set("P2P_Name", value)
  def p2p_name, do: get("P2P_Name")

  def put_fixed_sequenced_time(ms), do: put_integer("Fixed_Sequenced_Time", ms)
  def fixed_sequenced_time, do: get_integer("Fixed_Sequenced_Time")

  def put_data_handle_idle_timeout(ms), do: put_integer("DataHandle_Idle_Timeout", ms)
  def data_handle_idle_timeout, do: get_integer("DataHandle_Idle_Timeout")

  def put_data_handle_pool_scan_interval(ms),
    do: put_integer("DataHandle_Pool_Scan_Interval", ms)

  def data_handle_pool_scan_interval, do: get_integer("DataHandle_Pool_Scan_Interval")

  def put_ipc_serv_thread_count(count), do: put_integer("IPC_Serv_ThreadCount", count)
  def ipc_serv_thread_count, do: get_integer("IPC_Serv_ThreadCount")

  def put_ipc_serv_max_queue_length(length),
    do: put_integer("IPC_Serv_MaxQueueLength", length)

  def ipc_serv_max_queue_length, do: get_integer("IPC_Serv_MaxQueueLength")

  def put_ipc_serv_max_msg_size(size), do: put_integer("IPC_Serv_MaxMsgSize", size)
  def ipc_serv_max_msg_size, do: get_integer("IPC_Serv_MaxMsgSize")

  @doc """
  Number of no-response commands after which a NULL command is flushed.

  The key keeps its historical spelling `No_Reponse_Cmd_NULL_Flush_Threshold`
  (missing second "s" in "Response") to match the native table.
  """
  def put_null_flush_threshold(value),
    do: put_integer("No_Reponse_Cmd_NULL_Flush_Threshold", value)

  def null_flush_threshold, do: get_integer("No_Reponse_Cmd_NULL_Flush_Threshold")
end
