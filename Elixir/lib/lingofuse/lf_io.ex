defmodule LingoFuse.LfIo do
  @moduledoc """
  Wire framing and JSON policy - the single source of truth for how payloads
  are encoded on a LingoFuse `DataHandle`.

  ## Wire format (byte identical with the other bindings)

      [UTF-8 text][NUL]        strings
      [UTF-8 JSON text][NUL]   JSON documents
      [raw bytes][NUL]         arbitrary blobs written through write_string_bytes/2

  Reading is fault tolerant: when no NUL byte is present the whole remaining
  buffer is consumed. This matches the Pascal, Python, C++, C#, Go, Rust and
  JavaScript implementations, so a payload written by any of them can be read
  by this binding and vice versa.

  ## JSON policy

    * compact output, no indentation, no trailing newline,
    * literal UTF-8 (CJK and emoji are NOT escaped as `\\uXXXX`),
    * no HTML escaping (`<`, `>`, `&` stay literal),
    * decoding returns maps with binary keys, because that is what crosses
      the wire.

  Erlang/OTP 27+ ships the `:json` module, which follows exactly that policy,
  so no third party dependency is needed.
  """

  @doc """
  Serialises a term to compact UTF-8 JSON.

  Raises `ArgumentError` for terms the encoder cannot represent (pids,
  references, functions, ...). Callers that need a fallback should rescue.
  """
  @spec encode_json(term) :: binary
  def encode_json(term) do
    term
    |> :json.encode()
    |> IO.iodata_to_binary()
  end

  @doc """
  Parses a UTF-8 JSON document.

  Returns `{:ok, term}` or `{:error, reason}`; never raises, because a
  malformed payload from a remote peer is a protocol event, not a crash.
  """
  @spec decode_json(binary) :: {:ok, term} | {:error, term}
  def decode_json(binary) when is_binary(binary) do
    {:ok, :json.decode(binary)}
  rescue
    error -> {:error, error}
  end

  @doc "Appends the NUL terminator used by every LingoFuse string field."
  @spec frame(binary) :: binary
  def frame(binary) when is_binary(binary), do: binary <> <<0>>

  @doc """
  Splits a NUL framed buffer into `{text, rest}`.

  When no NUL is found the whole input is returned as `text` and `rest` is
  empty, matching the tolerant readers of the other bindings.
  """
  @spec unframe(binary) :: {binary, binary}
  def unframe(binary) when is_binary(binary) do
    case :binary.split(binary, <<0>>) do
      [text, rest] -> {text, rest}
      [text] -> {text, <<>>}
    end
  end
end
