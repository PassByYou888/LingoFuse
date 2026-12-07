defmodule LingoFuse do
  @moduledoc """
  Elixir binding for [LingoFuse](https://github.com/PassByYou888/LingoFuse),
  a multi-language, multi-platform IPC and distributed RPC framework.

  LingoFuse lets a Python service, a C++ node, a Pascal client and an Elixir
  node talk to each other over IPC or TCP with one binary protocol. This
  binding speaks the native C ABI directly through a NIF, so it interoperates
  byte for byte with the other twenty bindings in the repository.

  ## Getting started

      # in mix.exs the application starts automatically; in a script:
      {:ok, _} = LingoFuse.start_link()

      # 1. publish an application and its APIs
      app = LingoFuse.new_app("ElixirDemo", "elixir side of the demo")

      :ok =
        LingoFuse.handle(app, "add", fn request ->
          <<a::little-signed-32, b::little-signed-32>> = request.payload
          <<a + b::little-signed-32>>
        end)

      # 2. join the mesh
      LingoFuse.Framework.reset_prepare()
      {:ok, _} = LingoFuse.Framework.prepare_client("ipc:cross", app)
      :ok = LingoFuse.Framework.prepare_done()

      # 3. call a peer registered under application name "demo"
      {:ok, <<sum::little-signed-32>>} =
        LingoFuse.call("demo", "add", <<5::little-signed-32, 7::little-signed-32>>)

  ## Layering

    * `LingoFuse` - convenience facade, supervision tree
    * `LingoFuse.Framework` - network preparation, calls, queries, shutdown
    * `LingoFuse.AppHandle` - application handles and API registration
    * `LingoFuse.DataHandle` - the payload buffer and all its accessors
    * `LingoFuse.Dispatcher` - routes inbound traffic to Elixir handlers
    * `LingoFuse.NetworkEvents` - connect/disconnect messages
    * `LingoFuse.Options` - typed runtime options
    * `LingoFuse.Native` - the raw NIF surface (escape hatch)

  ## Supervision

  `start_link/1` starts four children:

    * `LingoFuse.TaskSupervisor` - one task per inbound request,
    * `LingoFuse.Dispatcher` - handler table and router,
    * `LingoFuse.StatusLog` - serialised reader of the native status ring,
    * `LingoFuse.NetworkEvents` - link state fan-out.

  Add it to your own supervision tree with `{LingoFuse, []}`.
  """

  alias LingoFuse.{AppHandle, DataHandle, Dispatcher, Framework, NetworkEvents, StatusLog}

  @default_timeout 5_000

  # ---------------------------------------------------------------------------
  # Supervision
  # ---------------------------------------------------------------------------

  def start_link(opts \\ []) do
    Supervisor.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  def child_spec(opts) do
    %{
      id: Keyword.get(opts, :name, __MODULE__),
      start: {__MODULE__, :start_link, [opts]},
      type: :supervisor
    }
  end

  @doc false
  def init(_opts) do
    children = [
      {Task.Supervisor, name: LingoFuse.TaskSupervisor},
      {StatusLog, name: StatusLog},
      {Dispatcher, name: Dispatcher, task_supervisor: LingoFuse.TaskSupervisor},
      {NetworkEvents, name: NetworkEvents}
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end

  # ---------------------------------------------------------------------------
  # Convenience facade
  # ---------------------------------------------------------------------------

  @doc "Creates an application handle. See `LingoFuse.AppHandle.create/2`."
  def new_app(name, description \\ ""), do: AppHandle.create(name, description)

  @doc """
  Registers a Call API on `app`.

  The handler receives a `LingoFuse.Request` and returns the response
  payload as a binary or iodata.
  """
  def handle(app, api, handler, opts \\ []), do: AppHandle.register_call(app, api, handler, opts)

  @doc "Registers a Notify API on `app`."
  def handle_notify(app, api, handler, opts \\ []),
    do: AppHandle.register_notify(app, api, handler, opts)

  @doc """
  Convenience call: creates a payload handle named `api`, writes `payload`
  and performs a synchronous call.

  Returns `{:ok, response_binary}` or `{:error, :timeout}`.
  """
  def call(app_name, api, payload \\ <<>>, timeout \\ @default_timeout) when is_binary(api) do
    handle = DataHandle.new(api)

    try do
      _ = DataHandle.from_binary(handle, payload)
      Framework.call_binary(app_name, handle, timeout)
    after
      DataHandle.close(handle)
    end
  end

  @doc "Convenience notify with a raw payload."
  def notify(app_name, api, payload \\ <<>>) when is_binary(api) do
    handle = DataHandle.new(api)

    try do
      _ = DataHandle.from_binary(handle, payload)
      Framework.notify(app_name, handle)
    after
      DataHandle.close(handle)
    end
  end

  @doc "Raises unless the native library can be used. Handy in test setup."
  def ensure_loaded!, do: Framework.ensure_loaded!()
end
