defmodule LingoFuse.NifBuilder do
  @moduledoc """
  Builds the LingoFuse NIF from `c_src/` into `nif/`.

  Used by `mix lingofuse.build_nif` and, when the shared object is missing,
  lazily by `LingoFuse.Native.load_nif/0` so that `mix test` works on a fresh
  checkout without a separate build step.

  Layout rules:

    * sources: `c_src/lingofuse_nif.c`, `c_src/lf_loader.c` (+ two headers),
    * intermediate objects and the build log: `temp/build/`,
    * result: `nif/lingofuse_nif.dll` (Linux/macOS: `.so`).

  Why `nif/` and not the OTP conventional `priv/`: Mix re-synchronises `priv/`
  into `_build/lib/<app>/priv` on every compile with a recursive copy. On the
  SMB-backed source trees this project lives on that copy fails once the target
  already exists (the volume neither supports symlinks nor reliable deletion),
  which breaks every second `mix compile`. `nif/` is not touched by Mix, so the
  build stays reproducible. `priv/lingofuse_nif` is still probed at load time,
  so a Hex/packaged layout keeps working.

  No path is hard coded: the ERTS include directory is derived from the
  running VM, and everything else is relative to the project root, so the
  directory can be copied anywhere.

  Compiler selection: `LINGOFUSE_CC`, else `clang`, else `gcc`, else `cl`
  (MSVC). Unsupported on other toolchains by design - the three cover every
  platform the other bindings support.
  """

  @sources ["c_src/lingofuse_nif.c", "c_src/lf_loader.c"]
  @headers ["c_src/lf_bindings.h", "c_src/lf_loader.h"]
  @lib_name "lingofuse_nif"
  @artifact_dir "nif"
  @object_dir Path.join("temp", "build")

  @doc "Absolute path of the shared object this builder produces."
  def target_path, do: Path.expand(Path.join(@artifact_dir, @lib_name <> lib_ext()))

  @doc "True when `c_src/` exists (i.e. we are inside the binding project)."
  def sources_available?, do: File.dir?("c_src")

  @doc "True when the shared object exists and is newer than every source."
  def up_to_date? do
    target = target_path()

    File.exists?(target) and
      Enum.all?(@sources ++ @headers, fn source ->
        case {File.stat(source), File.stat(target)} do
          {{:ok, s}, {:ok, t}} -> s.mtime <= t.mtime
          _ -> false
        end
      end)
  end

  @doc """
  Builds the NIF. Returns `:ok`, `:skipped` or raises with compiler output.
  """
  def build(opts \\ []) do
    force = Keyword.get(opts, :force, false)

    cond do
      skip?() ->
        :skipped

      not sources_available?() ->
        :skipped

      not force and up_to_date?() ->
        :skipped

      true ->
        do_build()
        :ok
    end
  end

  defp skip? do
    case System.get_env("LINGOFUSE_SKIP_NIF") do
      nil ->
        false

      value ->
        String.downcase(String.trim(value)) in ["1", "true", "yes", "on"]
    end
  end

  defp do_build do
    target = target_path()
    include_dir = erts_include_dir()

    File.mkdir_p!(@artifact_dir)
    File.mkdir_p!(@object_dir)

    {cc, kind} = find_compiler()

    log("building #{Path.relative_to_cwd(target)} with #{cc}")
    log("erts include: #{include_dir}")

    objects =
      Enum.map(@sources, fn source ->
        object = Path.join(@object_dir, Path.basename(source, ".c") <> obj_ext())
        compile_one(cc, kind, include_dir, source, object)
        object
      end)

    File.rm(target)
    link(cc, kind, objects, target)

    unless File.exists?(target) and File.stat!(target).size > 0 do
      raise "the compiler produced no usable #{target}"
    end

    log("built #{Path.relative_to_cwd(target)} (#{File.stat!(target).size} bytes)")
  end

  defp erts_include_dir do
    root = :code.root_dir() |> to_string()
    version = :erlang.system_info(:version) |> to_string()
    dir = Path.join([root, "erts-" <> version, "include"])

    unless File.exists?(Path.join(dir, "erl_nif.h")) do
      raise "erl_nif.h not found in #{dir}; check the Erlang/OTP installation"
    end

    dir
  end

  defp find_compiler do
    case System.get_env("LINGOFUSE_CC") do
      cc when is_binary(cc) and cc != "" ->
        {cc, :gnu}

      _ ->
        cond do
          System.find_executable("clang") -> {"clang", :gnu}
          System.find_executable("gcc") -> {"gcc", :gnu}
          System.find_executable("cl") -> {"cl", :msvc}
          true -> raise "no C compiler found: install clang or gcc, or set LINGOFUSE_CC"
        end
    end
  end

  defp compile_one(cc, :gnu, include_dir, source, object) do
    run!(cc, ["-O2", "-Wall", "-Wextra", "-std=c11", "-I", include_dir, "-c", "-o", object, source])
  end

  defp compile_one(cc, :msvc, include_dir, source, object) do
    run!(cc, ["/nologo", "/O2", "/W3", "/MD", "/I#{include_dir}", "/Fo#{object}", "/c", source])
  end

  defp link(cc, :gnu, objects, target) do
    extra =
      case :os.type() do
        # enif_* live in beam.smp.dll and are bound by the Windows loader.
        # The import library clang emits is redirected to temp/build so that
        # only the shared object lands in priv/.
        {:win32, _} ->
          implib = Path.join(@object_dir, @lib_name <> ".lib")
          ["-Wl,/FORCE:UNRESOLVED", "-Wl,/IMPLIB:#{implib}"]

        _ ->
          []
      end

    run!(cc, ["-shared", "-o", target] ++ objects ++ extra)
  end

  defp link(cc, :msvc, objects, target) do
    run!(cc, ["/nologo", "/LD", "/Fe#{target}"] ++ objects ++ ["/link", "/FORCE:UNRESOLVED"])
  end

  defp run!(cc, args) do
    case System.cmd(cc, args, stderr_to_stdout: true) do
      {_output, 0} ->
        :ok

      {output, status} ->
        raise "#{cc} failed with status #{status}:\n#{output}"
    end
  end

  defp lib_ext do
    case :os.type() do
      {:win32, _} -> ".dll"
      _ -> ".so"
    end
  end

  defp obj_ext do
    case :os.type() do
      {:win32, _} -> ".obj"
      _ -> ".o"
    end
  end

  defp log(message), do: IO.puts("[lingofuse_nif] " <> message)
end
