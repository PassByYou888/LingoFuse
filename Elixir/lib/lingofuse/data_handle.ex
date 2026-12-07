defmodule LingoFuse.DataHandle do
  @moduledoc """
  A binary buffer with an attached API name - the payload unit of LingoFuse.

  Every message on the wire is a `DataHandle`. The API name given at creation
  time (e.g. `"add"`) is what the receiving side dispatches on, so a caller
  normally creates one handle per outbound call:

      request = LingoFuse.DataHandle.new("add")
      LingoFuse.DataHandle.write_int32(request, 5)
      LingoFuse.DataHandle.write_int32(request, 7)

  ## Position based, like a file

  Reads and writes advance an internal cursor. `size/1` and `pos/1` expose
  the buffer geometry, `set_pos/2` and `truncate/1` let you rewind.
  `to_binary/1` returns the whole payload without moving the cursor.

  ## Two lifetimes

    * `new/1` - auto recycled. The library keeps the handle in an idle pool
      and releases it after ten idle minutes even if you never call `close/1`.
      This is the right choice for request and response payloads.
    * `new_permanent/1` - only released by `close/1` or `LingoFuse.Framework.shutdown/0`.
      Use it for templates you write once and clone from.

  A handle is a NIF resource, therefore its memory is also reclaimed when the
  term is garbage collected. `close/1` is still recommended because it frees
  the native buffer immediately instead of waiting for the next GC.

  ## Strings and JSON

  `write_string/2` appends a NUL terminator, `read_string/1` stops at the
  first NUL. `write_json/2` and `read_json/1` use `LingoFuse.LfIo`, which is
  byte compatible with the Python, C++, Pascal and JavaScript bindings.

  All fixed width accessors are little endian, matching the rest of the
  toolchain.
  """

  alias LingoFuse.{Error, LfIo, Native}

  @enforce_keys [:ref, :api]
  defstruct [:ref, :api, kind: :auto]

  @type t :: %__MODULE__{ref: reference, api: String.t(), kind: :auto | :permanent}

  # ---------------------------------------------------------------------------
  # Creation
  # ---------------------------------------------------------------------------

  @doc "Creates an auto recycled handle bound to `api` (for example `\"add\"`)."
  @spec new(String.t()) :: t
  def new(api) when is_binary(api) do
    case Native.create_data(api) do
      ref when is_reference(ref) -> %__MODULE__{ref: ref, api: api, kind: :auto}
      {:error, reason} -> raise Error, reason: reason
    end
  end

  @doc "Creates a handle that is never recycled by the idle pool."
  @spec new_permanent(String.t()) :: t
  def new_permanent(api) when is_binary(api) do
    case Native.create_data_permanent(api) do
      ref when is_reference(ref) -> %__MODULE__{ref: ref, api: api, kind: :permanent}
      {:error, reason} -> raise Error, reason: reason
    end
  end

  @doc "Frees the native buffer now. Safe to call twice."
  @spec close(t) :: :ok
  def close(%__MODULE__{ref: ref}), do: Native.free_data(ref)

  # ---------------------------------------------------------------------------
  # Geometry
  # ---------------------------------------------------------------------------

  @doc "Total payload size in bytes."
  @spec size(t) :: non_neg_integer
  def size(%__MODULE__{ref: ref}), do: Native.get_size(ref)

  @doc "Current read/write cursor."
  @spec pos(t) :: non_neg_integer
  def pos(%__MODULE__{ref: ref}), do: Native.get_pos(ref)

  @doc "Moves the cursor."
  @spec set_pos(t, non_neg_integer) :: :ok
  def set_pos(%__MODULE__{ref: ref}, pos) when is_integer(pos) and pos >= 0 do
    Native.set_pos(ref, pos)
  end

  @doc "Resizes the buffer, truncating from the end when `size` is smaller."
  @spec set_size(t, non_neg_integer) :: :ok
  def set_size(%__MODULE__{ref: ref}, size) when is_integer(size) and size >= 0 do
    Native.set_size(ref, size)
  end

  @doc "Empties the buffer and rewinds the cursor."
  @spec reset(t) :: t
  def reset(%__MODULE__{} = handle) do
    :ok = set_pos(handle, 0)
    :ok = set_size(handle, 0)
    handle
  end

  @doc "Returns the whole payload as a binary without moving the cursor."
  @spec to_binary(t) :: binary
  def to_binary(%__MODULE__{ref: ref}), do: Native.to_binary(ref)

  @doc "Replaces the payload with `binary`."
  @spec from_binary(t, binary) :: t
  def from_binary(%__MODULE__{ref: ref} = handle, binary) when is_binary(binary) do
    :ok = Native.from_binary(ref, binary)
    handle
  end

  @doc "Convenience: creates a new handle bound to `api` and pre-fills it."
  @spec new_filled(String.t(), binary) :: t
  def new_filled(api, binary) when is_binary(api) and is_binary(binary) do
    api |> new() |> from_binary(binary)
  end

  # ---------------------------------------------------------------------------
  # Raw access
  # ---------------------------------------------------------------------------

  @doc "Appends raw bytes. Returns the number of bytes written."
  @spec write(t, iodata) :: non_neg_integer
  def write(%__MODULE__{ref: ref}, data) do
    Native.write_buffer(ref, IO.iodata_to_binary(data))
  end

  @doc "Reads exactly `count` bytes; raises when the buffer is shorter."
  @spec read(t, non_neg_integer) :: binary
  def read(%__MODULE__{ref: ref}, count) when is_integer(count) and count >= 0 do
    case Native.read_buffer(ref, count) do
      {:ok, bin} when byte_size(bin) == count ->
        bin

      {:ok, bin} ->
        raise Error,
          reason: :short_read,
          message: "expected #{count} bytes, got #{byte_size(bin)}"

      {:error, _} ->
        raise Error, reason: :short_read, message: "expected #{count} bytes, got 0"
    end
  end

  # ---------------------------------------------------------------------------
  # Integers and floats (little endian)
  # ---------------------------------------------------------------------------

  def write_int8(h, v), do: put(h, <<v::signed-8>>)
  def write_uint8(h, v), do: put(h, <<v::unsigned-8>>)
  def write_int16(h, v), do: put(h, <<v::little-signed-16>>)
  def write_uint16(h, v), do: put(h, <<v::little-unsigned-16>>)
  def write_int32(h, v), do: put(h, <<v::little-signed-32>>)
  def write_uint32(h, v), do: put(h, <<v::little-unsigned-32>>)
  def write_int64(h, v), do: put(h, <<v::little-signed-64>>)
  def write_uint64(h, v), do: put(h, <<v::little-unsigned-64>>)
  def write_single(h, v), do: put(h, <<v::little-float-32>>)
  def write_double(h, v), do: put(h, <<v::little-float-64>>)

  def read_int8(h), do: get(h, 1, &match_int8/1)
  def read_uint8(h), do: get(h, 1, &match_uint8/1)
  def read_int16(h), do: get(h, 2, &match_int16/1)
  def read_uint16(h), do: get(h, 2, &match_uint16/1)
  def read_int32(h), do: get(h, 4, &match_int32/1)
  def read_uint32(h), do: get(h, 4, &match_uint32/1)
  def read_int64(h), do: get(h, 8, &match_int64/1)
  def read_uint64(h), do: get(h, 8, &match_uint64/1)
  def read_single(h), do: get(h, 4, &match_single/1)
  def read_double(h), do: get(h, 8, &match_double/1)

  defp match_int8(<<v::signed-8>>), do: v
  defp match_uint8(<<v::unsigned-8>>), do: v
  defp match_int16(<<v::little-signed-16>>), do: v
  defp match_uint16(<<v::little-unsigned-16>>), do: v
  defp match_int32(<<v::little-signed-32>>), do: v
  defp match_uint32(<<v::little-unsigned-32>>), do: v
  defp match_int64(<<v::little-signed-64>>), do: v
  defp match_uint64(<<v::little-unsigned-64>>), do: v
  defp match_single(<<v::little-float-32>>), do: v
  defp match_double(<<v::little-float-64>>), do: v

  defp get(handle, count, matcher) do
    handle |> read(count) |> matcher.()
  end

  defp put(handle, binary) do
    case write(handle, binary) do
      written when written == byte_size(binary) ->
        :ok

      written ->
        raise Error,
          reason: :short_read,
          message: "expected to write #{byte_size(binary)} bytes, wrote #{written}"
    end
  end

  # ---------------------------------------------------------------------------
  # Strings (NUL framed)
  # ---------------------------------------------------------------------------

  @doc """
  Appends a UTF-8 string plus the NUL terminator required by the protocol.
  """
  @spec write_string(t, String.t()) :: :ok
  def write_string(%__MODULE__{} = handle, value) when is_binary(value) do
    put(handle, LfIo.frame(value))
  end

  @doc """
  Appends raw bytes plus the NUL terminator (no UTF-8 validation).

  This is the primitive the other bindings call `write_string_bytes`.
  """
  @spec write_string_bytes(t, binary) :: :ok
  def write_string_bytes(%__MODULE__{} = handle, value) when is_binary(value) do
    put(handle, LfIo.frame(value))
  end

  @doc """
  Reads a NUL terminated string and advances the cursor past the terminator.

  A buffer without a NUL yields the whole remainder (tolerant read).
  """
  @spec read_string(t) :: binary
  def read_string(%__MODULE__{} = handle) do
    # `read/2` moves the cursor, so remember where the string starts: the
    # cursor must end up just past the terminator, not at "end + consumed".
    # The presence of the terminator is checked on the raw bytes, because a
    # trailing string (the terminator is the last byte of the buffer) has an
    # empty tail and cannot be recognised from `LfIo.unframe/1` alone.
    start = pos(handle)
    remaining = size(handle) - start
    raw = if remaining > 0, do: read(handle, remaining), else: <<>>

    case :binary.match(raw, <<0>>) do
      {offset, 1} ->
        :ok = set_pos(handle, start + offset + 1)
        binary_part(raw, 0, offset)

      :nomatch ->
        :ok = set_pos(handle, start + byte_size(raw))
        raw
    end
  end

  @doc "Reads `count` raw bytes (no NUL handling)."
  @spec read_string_bytes(t, non_neg_integer) :: binary
  def read_string_bytes(%__MODULE__{} = handle, count), do: read(handle, count)

  # ---------------------------------------------------------------------------
  # JSON
  # ---------------------------------------------------------------------------

  @doc """
  Writes `term` as compact UTF-8 JSON plus the NUL terminator.
  """
  @spec write_json(t, term) :: {:ok, non_neg_integer} | {:error, term}
  def write_json(%__MODULE__{} = handle, term) do
    body = LfIo.encode_json(term)
    {:ok, write(handle, LfIo.frame(body))}
  rescue
    error -> {:error, error}
  end

  @doc """
  Reads a JSON document from the **start** of the buffer.

  The cursor is rewound first, matching the Python and C# bindings, so
  `read_json/1` can be called on a request handle without knowing its
  current position.

  Returns `{:ok, term}` or `{:error, :empty}` / `{:error, {:invalid_json, reason}}`.
  """
  @spec read_json(t) :: {:ok, term} | {:error, :empty | {:invalid_json, term}}
  def read_json(%__MODULE__{} = handle) do
    :ok = set_pos(handle, 0)
    body = to_binary(handle)

    cond do
      byte_size(body) == 0 ->
        {:error, :empty}

      true ->
        case LfIo.decode_json(LfIo.unframe(body) |> elem(0)) do
          {:ok, term} -> {:ok, term}
          {:error, reason} -> {:error, {:invalid_json, reason}}
        end
    end
  end

  @doc "Same as `read_json/1` but raises `LingoFuse.Error` on failure."
  @spec read_json!(t) :: term
  def read_json!(%__MODULE__{} = handle) do
    case read_json(handle) do
      {:ok, term} ->
        term

      {:error, reason} ->
        raise Error, reason: :bad_json, message: "cannot decode JSON payload: #{inspect(reason)}"
    end
  end

  # ---------------------------------------------------------------------------
  # Sender identity (input handles only)
  # ---------------------------------------------------------------------------

  @doc """
  The 32 byte UID of the peer that produced this payload.

  Only meaningful on a handle received by a handler (the framework injects
  the sender identity into inbound payloads). For handles you created
  yourself it returns 32 zero bytes.
  """
  @spec sender_uid(t) :: binary
  def sender_uid(%__MODULE__{ref: ref}) do
    case Native.get_p2p_uid(ref) do
      {:ok, uid} -> uid
      _ -> :binary.copy(<<0>>, 32)
    end
  end

  @doc "The P2P group name of the peer that produced this payload (may be empty)."
  @spec sender_p2p_name(t) :: binary
  def sender_p2p_name(%__MODULE__{ref: ref}) do
    case Native.get_p2p_name(ref) do
      {:ok, name} -> name
      _ -> ""
    end
  end

  @doc "Formats a UID as lowercase hex, the representation used in logs."
  @spec uid_to_string(binary) :: String.t()
  def uid_to_string(uid) when is_binary(uid), do: Base.encode16(uid, case: :lower)
end
