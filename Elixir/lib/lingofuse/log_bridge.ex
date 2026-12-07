defmodule LingoFuse.LogBridge do
  @moduledoc """
  Two way bridge between the Elixir logger and the LingoFuse status stream.

  LingoFuse keeps one process wide status ring (see `LingoFuse.StatusLog`)
  that every language binding writes to, which makes it the natural place to
  correlate events when a Python client, a Pascal service and an Elixir node
  run together. This module plugs the Elixir side into it:

    * `attach/1` installs a `:logger` handler that copies selected Elixir log
      events into the native status ring,
    * `pump/1` drains the native ring and re-emits the lines through the
      Elixir logger, for the opposite direction.

  Neither direction is automatic: a library should not silently inject log
  traffic into a host application, so both are explicit calls.

  ## Example

      LingoFuse.Options.put_quiet(false)
      :ok = LingoFuse.LogBridge.attach(level: :info, prefix: "elixir: ")
      LingoFuse.Framework.prepare_done()

      # ... run the scenario ...

      LingoFuse.LogBridge.pump(level: :info, prefix: "lf: ")
      :ok = LingoFuse.LogBridge.detach()

  ## Limits

  A native status entry is truncated at 64 KB and the ring keeps 1000
  entries, dropping the oldest on overflow. `max_bytes: 2_000` is the
  default here so that a single formatted stack trace cannot flush the useful
  part of the ring.
  """

  @behaviour :logger_handler

  require Logger

  alias LingoFuse.StatusLog

  @handler_id :lingofuse_status_bridge
  @default_max_bytes 2_000

  # ---------------------------------------------------------------------------
  # Attach / detach
  # ---------------------------------------------------------------------------

  @doc """
  Installs the logger handler.

  Options:

    * `:level` - minimum Elixir level copied to the status ring (`:info`),
    * `:prefix` - prepended to every copied line (`"[elixir] "`),
    * `:max_bytes` - hard cap per entry, longer text is truncated (`2000`).

  Returns `:ok`, or `{:error, reason}` when the handler is already installed.
  """
  def attach(opts \\ []) do
    # The key is `min_level`, not `:level`: `logger` consumes a `:level` entry
    # into its own filter set and removes it from the handler config, which
    # would leave `log/2` without its threshold.
    config = %{
      min_level: Keyword.get(opts, :level, :info),
      prefix: Keyword.get(opts, :prefix, "[elixir] "),
      max_bytes: Keyword.get(opts, :max_bytes, @default_max_bytes)
    }

    case :logger.add_handler(@handler_id, __MODULE__, config) do
      :ok -> :ok
      {:error, {:already_exist, _}} -> {:error, :already_attached}
      other -> other
    end
  end

  @doc "Removes the logger handler. Safe to call when it is not installed."
  def detach do
    case :logger.remove_handler(@handler_id) do
      :ok -> :ok
      {:error, _} -> :ok
    end
  end

  @doc "True when `attach/1` has installed the handler."
  def attached? do
    match?({:ok, _}, :logger.get_handler_config(@handler_id))
  end

  # ---------------------------------------------------------------------------
  # Native -> Elixir
  # ---------------------------------------------------------------------------

  @doc """
  Drains the native status ring and logs every entry through `Logger`.

  Options: `:level` (`:info`), `:prefix` (`"[lf] "`), `:limit` (`1000`).

  Returns `{:ok, count}` with the number of forwarded entries.
  """
  def pump(opts \\ []) do
    level = Keyword.get(opts, :level, :info)
    prefix = Keyword.get(opts, :prefix, "[lf] ")
    limit = Keyword.get(opts, :limit, 1_000)

    lines = StatusLog.drain(limit)

    Enum.each(lines, fn line ->
      Logger.log(level, prefix <> line)
    end)

    {:ok, length(lines)}
  end

  # ---------------------------------------------------------------------------
  # :logger_handler callbacks
  # ---------------------------------------------------------------------------

  @impl :logger_handler
  def log(%{level: level, msg: msg}, config) do
    min_level = Map.get(config, :min_level, :info)

    if :logger.compare_levels(level, min_level) != :lt do
      text = format_msg(msg)
      StatusLog.post(Map.get(config, :prefix, "") <> truncate(text, Map.get(config, :max_bytes, @default_max_bytes)))
    end

    :ok
  end

  @impl :logger_handler
  def adding_handler(config), do: {:ok, config}

  @impl :logger_handler
  def removing_handler(_config), do: :ok

  @impl :logger_handler
  def changing_config(_set_or_update, _old, new), do: {:ok, new}

  # ---------------------------------------------------------------------------
  # Internals
  # ---------------------------------------------------------------------------

  defp format_msg({:string, chardata}) do
    IO.chardata_to_string(chardata)
  rescue
    _ -> inspect(chardata)
  end

  defp format_msg({format, args}) when is_list(args) do
    IO.chardata_to_string(:io_lib.format(format, args))
  rescue
    _ -> inspect({format, args})
  end

  defp format_msg({:report, report}) do
    # `:report` payloads are opaque terms; inspecting them keeps the bridge
    # free of assumptions about the producer's report callback.
    inspect(report)
  end

  defp format_msg(other), do: inspect(other)

  # The native side truncates at 64 KB, but a truncated stack trace is worse
  # than useless inside a shared ring, so cap much earlier and keep the head.
  defp truncate(text, max_bytes) when byte_size(text) <= max_bytes, do: text

  defp truncate(text, max_bytes) do
    binary_part(text, 0, max_bytes) <> "...(truncated)"
  end
end
