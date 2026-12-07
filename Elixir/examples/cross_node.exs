# Elixir worker node for the LingoFuse cross-language demo.
#
# Peer of py/cross/cross_node.py: publishes application "demo" with the
# "add", "inv_seri" and "whoami" Call APIs and joins the mesh through
# "ipc:cross", so a Python, Pascal, C++ or any other client can call it
# without knowing that the node is written in Elixir.
#
# Run from the binding root:
#
#     mix run examples/cross_node.exs
#
# Press Enter to stop the node.

defmodule CrossDemo do
  @moduledoc false

  # Splits a NUL terminated string off the front of `binary`.
  def take_cstr(binary) do
    case :binary.split(binary, <<0>>) do
      [text, rest] -> {text, rest}
      [text] -> {text, <<>>}
    end
  end

  # Payload: uint8, uint16, uint32, uint64, string, single.
  # Answer : the same six values in reverse order, exactly like
  #          py/cross/cross_node.py does.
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

alias LingoFuse.{DataHandle, Framework}

{:ok, _pid} = LingoFuse.start_link()

app = LingoFuse.new_app("demo", "Elixir cross node instance")

:ok =
  LingoFuse.handle(app, "add", fn request ->
    <<a::little-signed-32, b::little-signed-32>> = request.payload
    sum = a + b
    IO.puts("[Node] add(#{a}, #{b}) = #{sum}")
    # Bit string construction truncates to 32 bits, which reproduces the
    # 32 bit overflow behaviour of the other bindings.
    <<sum::little-signed-32>>
  end)

:ok =
  LingoFuse.handle(app, "inv_seri", fn request ->
    IO.puts("[Node] inv_seri <- #{byte_size(request.payload)} bytes")
    CrossDemo.inv_seri(request.payload)
  end)

# `identity: true` makes the framework attach the caller UID and P2P name
# to the request, which is how a node answers "who am I talking to".
:ok =
  LingoFuse.handle(
    app,
    "whoami",
    fn request ->
      IO.puts("[Node] whoami uid=#{DataHandle.uid_to_string(request.uid)}")
      request.uid
    end,
    identity: true
  )

# Deployment mode: the node may start before the service registry exists
# and reconnects automatically (same option the Python node sets).
LingoFuse.Options.put_wait_connection_ready_ok(false)

Framework.reset_prepare()
{:ok, _} = Framework.prepare_client("ipc:cross", app)
:ok = Framework.prepare_done()

IO.puts("[OK] Elixir node 'demo' ready on ipc:cross, waiting for requests...")
IO.puts("[INFO] Press Enter to stop this node...")
_ = IO.gets("")

Framework.exit_main_thread()
Framework.shutdown()
IO.puts("[OK] Elixir node shutdown complete.")
