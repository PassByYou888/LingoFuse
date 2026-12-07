defmodule LingoFuse.Request do
  @moduledoc """
  One inbound Call or Notify, as delivered to a Handler.

  Fields:

    * `api` - the API name the peer called (`"add"`, ...),
    * `namespace` - `:app` for app bound APIs, `:p2p` for the process wide
      P2P registry,
    * `payload` - the raw request bytes, exactly as the peer wrote them.
      Decode with the `LingoFuse.DataHandle` helpers on a handle you create,
      or plain binary pattern matching:
      `<<a::little-signed-32, b::little-signed-32>> = request.payload`,
    * `uid` - 32 byte sender UID, or `nil` when the registration did not ask
      for the identity,
    * `p2p_name` - the sender's P2P group name (empty binary when unset).

  A handler for a **Call** returns the response payload (binary or iodata).
  Returning `nil` sends an empty response. A handler for a **Notify** may
  return anything; it is ignored.
  """

  defstruct [:api, :namespace, :payload, :uid, :p2p_name]

  @type t :: %__MODULE__{
          api: String.t(),
          namespace: :app | :p2p,
          payload: binary,
          uid: binary | nil,
          p2p_name: binary | nil
        }
end
