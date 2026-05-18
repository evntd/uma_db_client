defmodule UmaDbClient.MixProject do
  use Mix.Project

  def project do
    [
      app: :uma_db_client,
      version: "0.1.0",
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      description: "Elixir gRPC client for UmaDB (DCB service)",
      package: package(),
      docs: docs(),
      deps: deps()
    ]
  end

  def application do
    [
      extra_applications: [:logger]
    ]
  end

  defp deps do
    [
      {:grpc, "~> 0.11"},
      {:protobuf, "~> 0.16"},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false}
    ]
  end

  defp package do
    [
      licenses: ["MIT"],
      links: %{"GitHub" => "https://github.com/evntd/umadb_client"}
    ]
  end

  defp docs do
    [
      main: "UmadbClient",
      extras: ["README.md"]
    ]
  end
end
