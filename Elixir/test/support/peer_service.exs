# Standalone Elixir peer used by the interop tests.
#
# Started as a *separate operating system process* so that the tests exercise
# the real IPC transport instead of an in-process shortcut. It publishes the
# application "elixir_peer" with three APIs:
#
#   * "add"      int32 + int32 -> int32   (binary payload, like the other bindings)
#   * "inv_seri" the six mixed type echo used by py/cross demos
#   * "whoami"   answers the caller uid   (identity: true)
#   * "seq_push" appends one uint32 to an ordered journal (ordered: true)
#   * "seq_dump" returns count + the whole journal, in insertion order
#
# "seq_push" is registered with `ordered: true` on purpose: the native side
# delivers sequenced notifications in FIFO order per (application, API), and
# ordered execution is what turns that delivery order into handler order.
#
# Usage:
#
#   elixir -pa <ebin> test/support/peer_service.exs <address> <ready_file> <seconds>

defmodule PeerService do
  @moduledoc false

  def take_cstr(binary) do
    case :binary.split(binary, <<0>>) do
      [text, rest] -> {text, rest}
      [text] -> {text, <<>>}
    end
  end

  def inv_seri(payload) do
    <<b::unsigned-8, w::little-unsigned-16, c::little-unsigned-32, u64::little-unsigned-64,
      rest::binary>> = payload

    {text, <<f::little-float-32>>} = take_cstr(rest)

    [
      <<f::little-float-32>>,
      text,
      <<0>>,
      <<u64::little-unsigned-64, c::little-unsigned-32, w::little-unsigned-16, b::unsigned-8>>
    ]
  end
end

[address, ready_file, seconds] = System.argv()

{:ok, _pid} = LingoFuse.start_link()

app = LingoFuse.new_app("elixir_peer", "standalone Elixir peer")

:ok =
  LingoFuse.handle(app, "add", fn request ->
    <<a::little-signed-32, b::little-signed-32>> = request.payload
    IO.puts("[Peer] add(#{a}, #{b})")
    <<a + b::little-signed-32>>
  end)

:ok = LingoFuse.handle(app, "inv_seri", fn request -> PeerService.inv_seri(request.payload) end)

:ok =
  LingoFuse.handle(
    app,
    "whoami",
    fn request ->
      IO.puts("[Peer] whoami uid=#{LingoFuse.DataHandle.uid_to_string(request.uid)}")
      request.uid
    end,
    identity: true
  )

# "owner" answers this node's own uid when the build exports
# LF_Get_Self_UID; it is kept so the peer reports zeros instead of crashing on
# builds without that optional accessor.
:ok =
  LingoFuse.handle(app, "owner", fn _request ->
    LingoFuse.Framework.self_uid() || <<0::256>>
  end)

{:ok, journal} = Agent.start_link(fn -> [] end)

:ok =
  LingoFuse.handle(
    app,
    "seq_push",
    fn request ->
      <<value::little-unsigned-32>> = request.payload
      Agent.update(journal, fn acc -> [value | acc] end)
      <<>>
    end,
    ordered: true
  )

:ok =
  LingoFuse.handle(app, "seq_dump", fn _request ->
    values = Agent.get(journal, fn acc -> Enum.reverse(acc) end)

    Enum.reduce(values, <<length(values)::little-unsigned-32>>, fn value, acc ->
      acc <> <<value::little-unsigned-32>>
    end)
  end)

LingoFuse.Framework.reset_prepare()
{:ok, _tag} = LingoFuse.Framework.prepare_service(address, address)
{:ok, _tag} = LingoFuse.Framework.prepare_client(address, app)

case LingoFuse.Framework.prepare_done() do
  :ok -> :ok
  {:error, :already_started} -> :ok
end

File.write!(ready_file, "ready")
IO.puts("[Peer] ready on #{address}")

# Reverse direction: once the Elixir test node publishes "elixir_client", call
# its "identity" API. That is the documented whoami pattern - the callee sees
# the caller uid in the request, which is the only way to learn a peer uid
# (this build does not export LF_Get_Self_UID).
spawn(fn ->
  deadline = System.monotonic_time(:millisecond) + 40_000

  wait = fn wait ->
    cond do
      LingoFuse.Framework.api?("elixir_client", "identity") ->
        request = LingoFuse.DataHandle.new("identity")

        case LingoFuse.Framework.call("elixir_client", request, 5_000) do
          {:ok, response} ->
            IO.puts("[Peer] identity answered #{inspect(LingoFuse.DataHandle.to_binary(response))}")
            LingoFuse.DataHandle.close(response)

          other ->
            IO.puts("[Peer] identity call -> #{inspect(other)}")
        end

        LingoFuse.DataHandle.close(request)

      System.monotonic_time(:millisecond) > deadline ->
        IO.puts("[Peer] identity: elixir_client never became visible")

      true ->
        Process.sleep(300)
        wait.(wait)
    end
  end

  wait.(wait)
end)

Process.sleep(String.to_integer(seconds) * 1000)
IO.puts("[Peer] stopping")
