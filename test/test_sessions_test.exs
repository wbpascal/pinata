defmodule TestSessionsTest do
  # The rule of TestSessions.empty_accounts/0: no test empties the accounts table while a session still runs.
  use ExUnit.Case, async: false
  import TestDriver, only: [wait_until: 1]

  setup do
    wait_until(fn -> match?({:ok, _}, WorldManager.World.zone_of(0, "RouN")) end)
    :ok = TestSessions.empty_accounts()
    Persistence.Repo.active().query!("DELETE FROM game_log")
    :ok
  end

  test "empty_accounts/0 waits for a Zone connection of the test VM that is still leaving" do
    p = TestDriver.in_world(TestDriver.endpoints(), "admin", "Test1235", create: %{})

    log =
      TestLog.capture(fn ->
        _ = TestClient.close(p.zone)
        _ = TestClient.close(p.wm)
        :ok = TestSessions.empty_accounts()
      end)

    repo = Persistence.Repo.active()
    left = "SELECT type FROM game_log WHERE character_id = #{p.id} AND type = 'world_left'"
    # the leave was saved before the accounts went: its row is there, its line is the leave line
    assert repo.query!(left).rows == [["world_left"]]
    assert [_] = Regex.scan(~r/\[info\] Zone: left the world: character #{p.id}, map RouN, peer/, log)
    refute log =~ "save at leave failed"
    assert repo.query!("SELECT count(*) FROM accounts").rows == [[0]]
  end

  test "only TestSessions.empty_accounts/0 empties the accounts table" do
    statement = "DELETE FROM " <> "accounts"

    hits =
      for file <- Path.wildcard(Path.expand("**/*.{ex,exs}", __DIR__)),
          File.read!(file) =~ statement,
          do: Path.relative_to(file, __DIR__)

    assert hits == ["support/test_sessions.ex"]
  end
end
