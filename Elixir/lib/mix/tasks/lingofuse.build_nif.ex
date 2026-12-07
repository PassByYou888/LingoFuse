defmodule Mix.Tasks.Lingofuse.BuildNif do
  @moduledoc """
  Builds the LingoFuse NIF into `nif/`.

      mix lingofuse.build_nif          # build when out of date
      mix lingofuse.build_nif --force  # always rebuild

  `nif/` rather than the OTP conventional `priv/`: see `LingoFuse.NifBuilder`
  for why. Objects and the compiler log go to `temp/build/`, so the source tree
  stays clean. `build.ps1` wraps this task together with `mix compile`.
  """

  use Mix.Task

  @shortdoc "Builds the LingoFuse NIF into priv/"

  @impl true
  def run(args) do
    {opts, _argv, _invalid} = OptionParser.parse(args, switches: [force: :boolean])

    case LingoFuse.NifBuilder.build(force: Keyword.get(opts, :force, false)) do
      :ok -> Mix.shell().info("[lingofuse_nif] done")
      :skipped -> Mix.shell().info("[lingofuse_nif] up to date (or skipped)")
    end
  end
end
