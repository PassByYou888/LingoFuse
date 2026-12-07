defmodule LingoFuse.Application do
  @moduledoc """
  Starts the LingoFuse supervision tree with the host application.

  Children:

    * `LingoFuse.TaskSupervisor` - one task per inbound request,
    * `LingoFuse.Dispatcher` - the handler table and router,
    * `LingoFuse.StatusLog` - serialised reader of the native status ring,
    * `LingoFuse.NetworkEvents` - connect/disconnect fan-out.

  Nothing here touches the native library: the NIF is loaded when the
  module is loaded, and the network is only started when you call
  `LingoFuse.Framework.prepare_done/0`. That keeps `mix test` cheap and lets
  a node run without ever joining a mesh.

  ## Why stop/1 shuts the native framework down

  The native library owns OS threads (the simulated main thread plus its
  worker pools). If the VM exits while a mesh is still running, those threads
  outlive the process teardown and the DLL ends up touching memory that no
  longer belongs to it - observed as an access violation during VM shutdown,
  with no Erlang crash dump because the fault happens off the scheduler.

  Stopping the application therefore performs the same orderly shutdown the
  documentation prescribes. It is idempotent, so an explicit
  `LingoFuse.Framework.shutdown/0` before exit stays valid.
  """

  use Application

  require Logger

  @impl true
  def start(_type, _args) do
    LingoFuse.start_link([])
  end

  @impl true
  def stop(_state) do
    LingoFuse.Framework.exit_main_thread()
    LingoFuse.Framework.shutdown()
    :ok
  catch
    kind, reason ->
      # Never let cleanup failure mask a successful run; just report it.
      Logger.debug("LingoFuse.Application.stop ignored #{inspect({kind, reason})}")
      :ok
  end
end
