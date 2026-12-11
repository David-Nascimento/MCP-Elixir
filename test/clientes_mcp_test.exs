defmodule ClientesMcpTest do
  use ExUnit.Case
  doctest ClientesMcp

  test "greets the world" do
    assert ClientesMcp.hello() == :world
  end
end
