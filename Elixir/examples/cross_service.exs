# Elixir service registry (beacon) for the LingoFuse cross-language demo.
#
# Peer of py/cross/cross_service.py: opens the IPC endpoint "ipc:cross" that
# nodes and clients use to discover each other. No business API is
# registered here.
#
# Run from the binding root in its own console:
#
#     mix run examples/cross_service.exs
#
# Press Enter to stop the registry.

alias LingoFuse.Framework

{:ok, _pid} = LingoFuse.start_link()

Framework.reset_prepare()
{:ok, _tag} = Framework.prepare_service("ipc:cross", "ipc:cross")

case Framework.prepare_done() do
  :ok ->
    IO.puts("[OK] Elixir service registry ready on ipc:cross")

  {:error, :already_started} ->
    # Native behaviour: the framework is already running, which is exactly
    # what we want here.
    IO.puts("[OK] service registry already running on ipc:cross")
end

IO.puts("[INFO] Press Enter to stop the service...")
_ = IO.gets("")

Framework.exit_main_thread()
Framework.shutdown()
IO.puts("[OK] service shutdown complete.")
