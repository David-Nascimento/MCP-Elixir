defmodule ClientesMcpTest do
  use ExUnit.Case

  test "o handler implementa o behaviour MCP.Server.Handler" do
    behaviours =
      ClientesMcp.Server.module_info(:attributes)
      |> Keyword.get_values(:behaviour)
      |> List.flatten()

    assert MCP.Server.Handler in behaviours
  end
end
