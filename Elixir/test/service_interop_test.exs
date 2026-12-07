defmodule LingoFuse.ServiceInteropTest do
  @moduledoc """
  Foreign clients calling an Elixir *service*.

  This is the direction that matters when Elixir hosts the business logic:
  a Python process (official `py/lingofuse` binding) and a Pascal process
  (`test/support/pascal/lf_client.pas`) connect to an application published
  by this BEAM and call it over IPC.

  Both clients write their findings to a JSON file, so the assertions do not
  depend on console formatting.
  """

  use ExUnit.Case, async: false

  alias LingoFuse.{AppHandle, DataHandle, Framework}

  @address "ipc:elixir_service"
  @app_name "elixir_service_node"

  setup_all do
    app = AppHandle.create(@app_name, "Elixir service used by foreign clients")

    :ok =
      AppHandle.register_call(app, "add", fn request ->
        <<a::little-signed-32, b::little-signed-32>> = request.payload
        <<a + b::little-signed-32>>
      end)

    :ok =
      AppHandle.register_call(app, "inv_seri", fn request ->
        <<b::unsigned-8, w::little-unsigned-16, c::little-unsigned-32, u64::little-unsigned-64,
          rest::binary>> = request.payload

        {text, <<f::little-float-32>>} = take_cstr(rest)

        [
          <<f::little-float-32>>,
          text,
          <<0>>,
          <<u64::little-unsigned-64, c::little-unsigned-32, w::little-unsigned-16, b::unsigned-8>>
        ]
      end)

    :ok =
      AppHandle.register_call(app, "json_echo", fn request ->
        # The payload is a NUL framed JSON document; decode it with the shared
        # policy so the answer is byte compatible with every other binding.
        {body, _rest} = LingoFuse.LfIo.unframe(request.payload)
        {:ok, document} = LingoFuse.LfIo.decode_json(body)

        handle = DataHandle.new("json_echo_reply")
        {:ok, _} = DataHandle.write_json(handle, Map.put(document, "peer", "elixir"))
        DataHandle.to_binary(handle)
      end)

    Framework.reset_prepare()
    {:ok, _tag} = Framework.prepare_service(@address, @address)
    {:ok, _tag} = Framework.prepare_client(@address, app)
    assert Framework.prepare_done() in [:ok, {:error, :already_started}]

    wait_until(fn -> Framework.app?(@app_name) end, 30_000)

    on_exit(fn ->
      Framework.exit_main_thread()
      Framework.shutdown()
    end)

    {:ok, app: app}
  end

  # The Python client imports the sibling `py/` binding; a copied checkout may
  # not carry it, in which case only this case is skipped. The Pascal client
  # below has no such dependency.
  if File.dir?(Path.expand("../../py/lingofuse", __DIR__)) or
       is_binary(System.get_env("LINGOFUSE_PY_ROOT")) do
    @tag :python_client
  else
    @tag skip: "sibling py/lingofuse not found (copied checkout); set LINGOFUSE_PY_ROOT to run this case"
  end

  test "a Python client can call the Elixir service" do
    python = System.find_executable("python") || System.find_executable("python3")
    if python == nil, do: flunk("no python interpreter in PATH")

    report_file = Path.join(temp_dir(), "py_client_report.json")
    File.rm(report_file)

    {output, status} =
      System.cmd(python, [Path.expand("test/support/py_client.py"), @address, report_file],
        stderr_to_stdout: true,
        cd: File.cwd!(),
        env: [{"PYTHONIOENCODING", "utf-8"}]
      )

    assert status == 0, "python client failed:\n#{output}"
    assert File.exists?(report_file), "python client wrote no report:\n#{output}"

    report = report_file |> File.read!() |> LingoFuse.LfIo.decode_json() |> elem(1)

    assert report["add"] == 12

    echo = report["inv_seri"]
    assert echo["uint8"] == 200
    assert echo["uint16"] == 0x10
    assert echo["uint32"] == 0x2F
    assert echo["uint64"] == 0x3F
    assert echo["string"] == "hello world"
    assert_in_delta echo["single"], 3.14, 1.0e-5

    document = report["json_echo"]
    assert document["peer"] == "elixir"
    assert document["a"] == 1
    assert document["text"] == "中文<>"
  end

  test "a Pascal client can call the Elixir service" do
    exe = pascal_client!()
    report_file = Path.join([temp_dir(), "pas_client_report.txt"])
    File.rm(report_file)

    port =
      Port.open({:spawn_executable, exe}, [
        :binary,
        :exit_status,
        :hide,
        args: [@address, report_file],
        cd: Path.dirname(exe)
      ])

    result = wait_for_exit(port, 60_000)
    assert result == 0, "pascal client exited with #{inspect(result)}"

    report = report_file |> File.read!() |> String.trim()
    assert report =~ "add=12"
    assert report =~ "inv_seri_ok"
    assert report =~ "json_ok"
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  defp take_cstr(binary) do
    case :binary.split(binary, <<0>>) do
      [text, rest] -> {text, rest}
      [text] -> {text, <<>>}
    end
  end

  # Builds the Pascal client through its .lpi (relative output paths) unless
  # the executable is already newer than its source.
  defp pascal_client! do
    # The .lpi places both the executable and the unit output in temp/pascal,
    # so the staging directory has to match it exactly.
    bin_dir = Path.expand(Path.join(["temp", "pascal", "bin"]))
    File.mkdir_p!(bin_dir)

    exe = Path.join(bin_dir, "lf_client.exe")
    source = Path.expand("test/support/pascal/lf_client.pas")
    lpi = Path.expand("test/support/pascal/lf_client.lpi")

    stale? = not File.exists?(exe) or File.stat!(source).mtime > File.stat!(exe).mtime

    if stale? do
      lazbuild = System.find_executable("lazbuild") || flunk("lazbuild not found in PATH")

      {output, status} =
        System.cmd(lazbuild, ["--build-all", "--no-write-project", lpi],
          stderr_to_stdout: true,
          cd: File.cwd!()
        )

      unless status == 0 and File.exists?(exe), do: flunk("lazbuild failed:\n#{output}")
    end

    source_dir = Path.expand("../Binary", File.cwd!())

    for name <- ["LingoFuse64.dll", "z_ipc_64.dll", "mimalloc64.dll", "mimalloc-redirect.dll"] do
      from = Path.join(source_dir, name)
      to = Path.join(bin_dir, name)
      if File.exists?(from) and not File.exists?(to), do: File.copy!(from, to)
    end

    exe
  end

  defp wait_for_exit(port, timeout) do
    receive do
      {^port, {:exit_status, status}} -> status
      {^port, {:data, _}} -> wait_for_exit(port, timeout)
    after
      timeout -> flunk("client process did not exit within the timeout")
    end
  end

  # The clients are told where to write their report, they do not create the
  # directory themselves: on a fresh checkout (or after clean.ps1) temp/ does
  # not exist and both clients would fail to write.
  defp temp_dir do
    dir = Path.expand(Path.join("temp", "service"))
    File.mkdir_p!(dir)
    dir
  end

  defp wait_until(fun, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    do_wait_until(fun, deadline)
  end

  defp do_wait_until(fun, deadline) do
    cond do
      fun.() ->
        :ok

      System.monotonic_time(:millisecond) > deadline ->
        flunk("condition did not become true within the timeout")

      true ->
        Process.sleep(200)
        do_wait_until(fun, deadline)
    end
  end
end
