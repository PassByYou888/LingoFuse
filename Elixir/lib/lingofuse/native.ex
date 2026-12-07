defmodule LingoFuse.Native do
  @moduledoc """
  Thin, generated-by-hand bridge to the LingoFuse native library.

  This module is the only place in the binding that talks to the C ABI.
  Every function is a one-to-one wrapper around a NIF entry point in
  `c_src/lingofuse_nif.c`; no logic lives here beyond locating and loading
  the shared object.

  Higher level modules (`LingoFuse.Framework`, `LingoFuse.DataHandle`,
  `LingoFuse.AppHandle`, ...) are the public API. Call this module directly
  only when you need an ABI level escape hatch.

  ## Loading

  The NIF is looked up in this order:

    1. the `LINGOFUSE_NIF` environment variable (path without extension),
    2. `<cwd>/nif/lingofuse_nif` (the layout produced by `mix lingofuse.build_nif`),
    3. `<app>/priv/lingofuse_nif` (packaged / release layout),
    4. `<ebin>/../priv/lingofuse_nif` and `<ebin>/../../nif/lingofuse_nif`
       (source-tree layouts).

  Loading a NIF is permanent for the lifetime of the VM: once loaded, later
  calls return `{:error, {:already_loaded, module}}` which this module
  treats as success.
  """

  @on_load :load_nif

  @doc false
  def load_nif do
    ensure_built()

    case do_load_nif() do
      :ok ->
        :ok

      {:error, {:already_loaded, _}} ->
        :ok

      {:error, reason} ->
        # Keep the module loadable: the binding reports a clear error when a
        # NIF entry point is used before a successful load, instead of
        # failing the whole application start-up.
        :persistent_term.put({__MODULE__, :load_error}, reason)
        :ok
    end
  end

  # Builds priv/lingofuse_nif.* on first use when the shared object is
  # missing or stale. Skipped automatically outside the binding project.
  defp ensure_built do
    LingoFuse.NifBuilder.build()
  rescue
    error ->
      :persistent_term.put({__MODULE__, :build_error}, Exception.message(error))
      :ok
  end

  defp do_load_nif do
    candidates()
    |> Enum.find_value(fn path ->
      case :erlang.load_nif(String.to_charlist(path), 0) do
        :ok -> :ok
        {:error, {:reload, _}} -> :ok
        {:error, {:already_loaded, _} = reason} -> {:error, reason}
        {:error, reason} -> {:error, {reason, path}}
      end
    end)
    || {:error, :nif_file_not_found}
  end

  defp candidates do
    env = System.get_env("LINGOFUSE_NIF")

    # The authoritative build output while working inside the project: Mix
    # does not manage nif/, so this copy can never lag behind a fresh build.
    source_nif = Path.expand(Path.join("nif", "lingofuse_nif"))

    priv =
      case :code.priv_dir(:lingofuse) do
        dir when is_list(dir) -> [to_string(dir) <> "/lingofuse_nif"]
        _ -> []
      end

    ebin_paths =
      case :code.which(__MODULE__) do
        path when is_list(path) ->
          ebin = Path.dirname(to_string(path))
          [Path.expand("../priv/lingofuse_nif", ebin), Path.expand("../../nif/lingofuse_nif", ebin)]

        _ ->
          []
      end

    [[env], [source_nif], priv, ebin_paths]
    |> List.flatten()
    |> Enum.filter(&is_binary/1)
  end

  @doc """
  Returns the loader diagnostics map, e.g.

      %{status: :ok, platform: "Windows 64-bit", expected_file: "LingoFuse64.dll",
        loaded_path: "<resolved by the loader>"}

  `status: :error` means the library itself could not be opened or a required
  symbol is missing; `nif_last_error/0` then explains why.
  """
  def nif_info, do: :erlang.nif_error(:nif_not_loaded)

  @doc "Last loader error message (empty string when the last load succeeded)."
  def nif_last_error, do: :erlang.nif_error(:nif_not_loaded)

  # ---- Data handles --------------------------------------------------------
  def create_data(_name), do: :erlang.nif_error(:nif_not_loaded)
  def create_data_permanent(_name), do: :erlang.nif_error(:nif_not_loaded)
  def free_data(_handle), do: :erlang.nif_error(:nif_not_loaded)
  def get_size(_handle), do: :erlang.nif_error(:nif_not_loaded)
  def set_size(_handle, _size), do: :erlang.nif_error(:nif_not_loaded)
  def get_pos(_handle), do: :erlang.nif_error(:nif_not_loaded)
  def set_pos(_handle, _pos), do: :erlang.nif_error(:nif_not_loaded)
  def write_buffer(_handle, _binary), do: :erlang.nif_error(:nif_not_loaded)
  def read_buffer(_handle, _count), do: :erlang.nif_error(:nif_not_loaded)
  def get_buffer(_handle), do: :erlang.nif_error(:nif_not_loaded)
  def to_binary(_handle), do: :erlang.nif_error(:nif_not_loaded)
  def from_binary(_handle, _binary), do: :erlang.nif_error(:nif_not_loaded)
  def get_p2p_uid(_handle), do: :erlang.nif_error(:nif_not_loaded)
  def get_p2p_name(_handle), do: :erlang.nif_error(:nif_not_loaded)

  # ---- App handles ---------------------------------------------------------
  def create_app(_name, _desc), do: :erlang.nif_error(:nif_not_loaded)
  def free_app(_handle), do: :erlang.nif_error(:nif_not_loaded)
  def generate_app_name, do: :erlang.nif_error(:nif_not_loaded)
  def app_name(_handle), do: :erlang.nif_error(:nif_not_loaded)
  def bind_app(_handle), do: :erlang.nif_error(:nif_not_loaded)

  # ---- Registration --------------------------------------------------------
  def register_call(_app, _name, _desc, _pid, _sync?, _identity?),
    do: :erlang.nif_error(:nif_not_loaded)

  def register_notify(_app, _name, _desc, _pid, _identity?),
    do: :erlang.nif_error(:nif_not_loaded)

  def register_p2p_call(_name, _desc, _pid, _sync?, _identity?),
    do: :erlang.nif_error(:nif_not_loaded)

  def register_p2p_notify(_name, _desc, _pid, _identity?),
    do: :erlang.nif_error(:nif_not_loaded)

  def unregister(_app, _name), do: :erlang.nif_error(:nif_not_loaded)
  def unregister_p2p(_name), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Answers a pending synchronous Call (see the dispatcher)."
  def reply(_ref, _payload), do: :erlang.nif_error(:nif_not_loaded)

  def set_sync_timeout(_ms), do: :erlang.nif_error(:nif_not_loaded)
  def get_sync_timeout, do: :erlang.nif_error(:nif_not_loaded)

  # ---- Local execution -----------------------------------------------------
  def local_call(_app, _param), do: :erlang.nif_error(:nif_not_loaded)
  def local_notify(_app, _param), do: :erlang.nif_error(:nif_not_loaded)

  # ---- Network preparation -------------------------------------------------
  def reset_prepare, do: :erlang.nif_error(:nif_not_loaded)
  def prepare_service(_listen, _physics), do: :erlang.nif_error(:nif_not_loaded)
  def prepare_client(_physics, _app), do: :erlang.nif_error(:nif_not_loaded)
  def prepare_done, do: :erlang.nif_error(:nif_not_loaded)
  def exit_main_thread, do: :erlang.nif_error(:nif_not_loaded)

  # ---- Remote invocation ---------------------------------------------------
  def call(_target, _param, _timeout), do: :erlang.nif_error(:nif_not_loaded)
  def uid_call(_uid, _param, _timeout), do: :erlang.nif_error(:nif_not_loaded)
  def p2pname_call(_group, _param, _timeout), do: :erlang.nif_error(:nif_not_loaded)

  def notify(_target, _param), do: :erlang.nif_error(:nif_not_loaded)
  def sequenced_notify(_target, _param), do: :erlang.nif_error(:nif_not_loaded)
  def uid_notify(_uid, _param), do: :erlang.nif_error(:nif_not_loaded)
  def uid_sequenced_notify(_uid, _param), do: :erlang.nif_error(:nif_not_loaded)
  def p2pname_notify(_group, _param), do: :erlang.nif_error(:nif_not_loaded)
  def p2pname_sequenced_notify(_group, _param), do: :erlang.nif_error(:nif_not_loaded)

  def async_call(_target, _param, _pid, _sequenced?), do: :erlang.nif_error(:nif_not_loaded)

  def uid_async_call(_uid, _param, _pid, _sequenced?),
    do: :erlang.nif_error(:nif_not_loaded)

  def p2pname_async_call(_group, _param, _pid, _sequenced?),
    do: :erlang.nif_error(:nif_not_loaded)

  # ---- Queries -------------------------------------------------------------
  def check_main_thread, do: :erlang.nif_error(:nif_not_loaded)
  def check_app(_name), do: :erlang.nif_error(:nif_not_loaded)
  def check_api(_app, _api), do: :erlang.nif_error(:nif_not_loaded)
  def check_uid(_uid), do: :erlang.nif_error(:nif_not_loaded)
  def check_uid_api(_uid, _api), do: :erlang.nif_error(:nif_not_loaded)
  def check_p2pname(_group), do: :erlang.nif_error(:nif_not_loaded)
  def check_p2pname_api(_group, _api), do: :erlang.nif_error(:nif_not_loaded)

  # ---- Options, status, events, shutdown -----------------------------------
  def set_option(_key, _value), do: :erlang.nif_error(:nif_not_loaded)
  def get_option(_key), do: :erlang.nif_error(:nif_not_loaded)
  def status_count, do: :erlang.nif_error(:nif_not_loaded)
  def get_status, do: :erlang.nif_error(:nif_not_loaded)
  def post_status(_text), do: :erlang.nif_error(:nif_not_loaded)
  def set_network_event(_on_connect, _on_disconnect), do: :erlang.nif_error(:nif_not_loaded)
  def shutdown, do: :erlang.nif_error(:nif_not_loaded)
  def self_uid, do: :erlang.nif_error(:nif_not_loaded)
end
