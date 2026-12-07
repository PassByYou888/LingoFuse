defmodule LingoFuse.AppHandle do
  @moduledoc """
  An application handle - the unit a set of APIs is published under.

  A peer addresses you by *application name* (`LingoFuse.Framework.call("Demo", ...)`)
  or by UID / P2P group name. The name is what other languages use as well,
  so it has to be stable across processes:

      app = LingoFuse.AppHandle.create("Demo", "demo application")

  Registering APIs is delegated to `LingoFuse.Dispatcher`, which owns the
  handler table and answers the native callbacks:

      LingoFuse.AppHandle.register_call(app, "add", fn req ->
        <<a::little-signed-32, b::little-signed-32>> = req.payload
        <<a + b::little-signed-32>>
      end)

  ## Lifetime

  The handle is a NIF resource: it is released on GC, on `close/1`, or on
  `LingoFuse.Framework.shutdown/0`. APIs registered under a closed handle
  disappear from the mesh within about three seconds (the framework
  broadcasts registrations periodically).
  """

  alias LingoFuse.{Dispatcher, Error, Native}

  @enforce_keys [:ref, :name]
  defstruct [:ref, :name]

  @type t :: %__MODULE__{ref: reference, name: String.t()}

  # ---------------------------------------------------------------------------
  # Creation
  # ---------------------------------------------------------------------------

  @doc """
  Creates an application handle.

  `name` must be non-empty and is case-insensitive on the wire. An empty
  name makes the native layer generate one, which is rarely what you want;
  `generate_name/0` exposes that behaviour explicitly.
  """
  @spec create(String.t(), String.t()) :: t
  def create(name, description \\ "") when is_binary(name) and is_binary(description) do
    case Native.create_app(name, description) do
      ref when is_reference(ref) -> %__MODULE__{ref: ref, name: Native.app_name(ref)}
      {:error, reason} -> raise Error, reason: reason
    end
  end

  @doc "Creates a handle with a framework generated application name."
  @spec create_generated(String.t()) :: t
  def create_generated(description \\ "") do
    create(generate_name(), description)
  end

  @doc "Asks the framework for a unique application name."
  @spec generate_name() :: String.t()
  def generate_name, do: Native.generate_app_name()

  @doc "Returns the application name the native layer actually published."
  @spec name(t) :: String.t()
  def name(%__MODULE__{ref: ref}), do: Native.app_name(ref)

  @doc "Binds the handle to the framework (idempotent, returns a boolean)."
  @spec bind(t) :: boolean
  def bind(%__MODULE__{ref: ref}), do: Native.bind_app(ref)

  @doc "Releases the handle immediately."
  @spec close(t) :: :ok
  def close(%__MODULE__{ref: ref}), do: Native.free_app(ref)

  # ---------------------------------------------------------------------------
  # API registration (delegates to the dispatcher)
  # ---------------------------------------------------------------------------

  @doc """
  Registers a Call API on this application.

  Options are documented in `LingoFuse.Dispatcher.register_call/4`:
  `:sync`, `:identity` and `:description`.
  """
  @spec register_call(t, String.t(), (LingoFuse.Request.t() -> iodata), keyword) ::
          :ok | {:error, term}
  def register_call(%__MODULE__{} = app, api, handler, opts \\ []) do
    Dispatcher.register_call(app, api, handler, opts)
  end

  @doc "Registers a Notify API on this application."
  @spec register_notify(t, String.t(), (LingoFuse.Request.t() -> any), keyword) ::
          :ok | {:error, term}
  def register_notify(%__MODULE__{} = app, api, handler, opts \\ []) do
    Dispatcher.register_notify(app, api, handler, opts)
  end

  @doc "Removes a previously registered API from this application."
  @spec unregister(t, String.t()) :: boolean
  def unregister(%__MODULE__{} = app, api), do: Dispatcher.unregister(app, api)
end
