defmodule LingoFuse.MixProject do
  use Mix.Project

  @version "1.0.0"

  def project do
    [
      app: :lingofuse,
      version: @version,
      elixir: "~> 1.15",
      start_permanent: Mix.env() == :prod,
      deps: [],
      description: "Elixir binding for the LingoFuse multi-language IPC/RPC framework",
      package: package(),
      docs: [main: "LingoFuse"]
    ]
  end

  def application do
    [
      extra_applications: [:logger],
      mod: {LingoFuse.Application, []}
    ]
  end

  defp package do
    [
      licenses: ["Apache-2.0"],
      files: ~w(lib c_src nif mix.exs README.md README_en.md)
    ]
  end
end
