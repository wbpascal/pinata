defmodule TestDriverTest do
  use ExUnit.Case, async: true

  @idle Path.expand("replay/transcripts/26_11_15_idle_in_world.txt", __DIR__)

  test "map_login/2 with the captured handle and name is the captured 0x1801" do
    transcript = Replay.Transcript.read!(@idle)
    %{payload: payload} = Enum.find(transcript.packets, &(&1.opcode == 0x1801 and &1.dir == :client))
    <<handle::little-16, _::binary>> = payload

    assert TestDriver.map_login(handle) == <<0x01, 0x18, payload::binary>>

    assert TestDriver.map_login(7, "Bobby") ==
             Proto.encode(%Proto.Packets.MapLoginReq{
               wm_handle: 7,
               char_name: "Bobby",
               checksums: binary_part(payload, 22, 1568)
             })
  end

  test "wait_until/2 returns :ok when the condition holds and fails the test after the tries" do
    assert TestDriver.wait_until(fn -> true end) == :ok
    assert_raise ExUnit.AssertionError, fn -> TestDriver.wait_until(fn -> false end, 1) end
  end
end
