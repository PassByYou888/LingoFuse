# Elixir client for the LingoFuse cross-language demo.
#
# Peer of py/cross/cross_call.py: connects to the "ipc:cross" mesh and calls
# the "add" and "inv_seri" APIs of application "demo", whichever language
# hosts that node. Every request is a raw binary payload, so the demo works
# against the Python, Pascal or C++ node without changes.
#
# Run from the binding root (a node must already be running):
#
#     mix run examples/cross_call.exs [iterations]

defmodule CrossDemo do
  @moduledoc false

  def take_cstr(binary) do
    case :binary.split(binary, <<0>>) do
      [text, rest] -> {text, rest}
      [text] -> {text, <<>>}
    end
  end

  # Calls add(a, b) on the remote node and returns the sum.
  def add(a, b) do
    request = LingoFuse.DataHandle.new("add")

    try do
      :ok = LingoFuse.DataHandle.write_int32(request, a)
      :ok = LingoFuse.DataHandle.write_int32(request, b)

      with {:ok, %LingoFuse.DataHandle{} = result} <- LingoFuse.Framework.call("demo", request),
           <<sum::little-signed-32>> <- LingoFuse.DataHandle.to_binary(result) do
        {:ok, sum}
      else
        {:error, reason} -> {:error, reason}
        other -> {:error, {:bad_reply, other}}
      end
    after
      LingoFuse.DataHandle.close(request)
    end
  end

  # Calls inv_seri with six mixed type parameters and decodes the echo.
  def inv_seri do
    request = LingoFuse.DataHandle.new("inv_seri")

    try do
      :ok = LingoFuse.DataHandle.write_uint8(request, 200)
      :ok = LingoFuse.DataHandle.write_uint16(request, 0x10)
      :ok = LingoFuse.DataHandle.write_uint32(request, 0x2F)
      :ok = LingoFuse.DataHandle.write_uint64(request, 0x3F)
      :ok = LingoFuse.DataHandle.write_string(request, "hello world")
      :ok = LingoFuse.DataHandle.write_single(request, 3.14)

      with {:ok, %LingoFuse.DataHandle{} = result} <- LingoFuse.Framework.call("demo", request) do
        <<f::little-float-32, rest::binary>> = LingoFuse.DataHandle.to_binary(result)

        {text, <<u64::little-unsigned-64, c::little-unsigned-32, w::little-unsigned-16,
                 b::unsigned-8>>} = CrossDemo.take_cstr(rest)

        {:ok, %{single: f, string: text, uint64: u64, uint32: c, uint16: w, uint8: b}}
      else
        {:error, reason} -> {:error, reason}
      end
    after
      LingoFuse.DataHandle.close(request)
    end
  end
end

alias LingoFuse.Framework

{:ok, _pid} = LingoFuse.start_link()

iterations =
  case System.argv() do
    [count | _] ->
      case Integer.parse(count) do
        {value, _} -> value
        :error -> 5
      end

    _ ->
      5
  end

Framework.reset_prepare()
{:ok, _} = Framework.prepare_client("ipc:cross", nil)
:ok = Framework.prepare_done()

IO.puts("[OK] Elixir client connected to ipc:cross")

Enum.each(1..iterations, fn index ->
  case CrossDemo.add(index, index * 10) do
    {:ok, sum} -> IO.puts("[Call #{index}] add(#{index}, #{index * 10}) = #{sum}")
    {:error, reason} -> IO.puts("[Call #{index}] add failed: #{inspect(reason)}")
  end

  case CrossDemo.inv_seri() do
    {:ok, echo} ->
      IO.puts(
        "[Call #{index}] inv_seri echo: single=#{echo.single} string=#{inspect(echo.string)} " <>
          "uint64=#{echo.uint64} uint32=#{echo.uint32} uint16=#{echo.uint16} uint8=#{echo.uint8}"
      )

    {:error, reason} ->
      IO.puts("[Call #{index}] inv_seri failed: #{inspect(reason)}")
  end
end)

Framework.exit_main_thread()
Framework.shutdown()
IO.puts("[OK] Elixir client shutdown complete.")
