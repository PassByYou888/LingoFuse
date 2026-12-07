defmodule LingoFuse.Error do
  @moduledoc """
  Raised when the native layer or the framework reports a failure.

  `reason` is always a short atom so callers can pattern match instead of
  parsing messages:

    * `:library_load_failed` - the native library, or a required export,
      could not be resolved (see `LingoFuse.Native.nif_info/0`),
    * `:create_failed` - `LF_CreateData` / `LF_CreateApp` returned NULL,
    * `:registration_failed` - the API name was rejected (duplicate, or the
      app handle is closed),
    * `:timeout` - the remote call produced an empty answer within the
      configured timeout,
    * `:closed` - the handle was already freed,
    * `:not_started` - the dispatcher is not running.
  """

  defexception [:message, :reason]

  @impl true
  def exception(opts) do
    reason = Keyword.get(opts, :reason, :unknown)
    message = Keyword.get(opts, :message) || default_message(reason)
    %__MODULE__{message: message, reason: reason}
  end

  defp default_message(:library_load_failed),
    do: "LingoFuse native library is not available (run LingoFuse.Native.nif_info/0)"

  defp default_message(:create_failed), do: "the native layer refused to create the handle"
  defp default_message(:registration_failed), do: "API registration was rejected"
  defp default_message(:timeout), do: "the call produced no answer before the timeout"
  defp default_message(:closed), do: "the handle has already been freed"
  defp default_message(:not_started), do: "LingoFuse dispatcher is not running"
  defp default_message(_), do: "LingoFuse error"
end
