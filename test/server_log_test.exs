defmodule ServerLogTest do
  # Raises the global Logger level while it captures.
  use ExUnit.Case, async: false

  require Logger

  test "a line is `date time [level] Part: message` in UTC" do
    assert Application.fetch_env!(:logger, :utc_log) == true

    # The handler that prints to the console, not the capture formatter.
    {:ok, %{formatter: {Logger.Formatter, f}}} = :logger.get_handler_config(:default)
    assert f.utc_log?

    # The capture holds the lines of every process, so the test reads only its own line (#258). The probe writes a
    # line of another process before it, as a connection that an earlier test closed can.
    log =
      TestLog.capture(fn ->
        Task.async(fn -> Logger.debug("Probe: line of another process") end) |> Task.await()
        Logger.info("Test: line")
      end)

    assert log =~ "[debug] Probe: line of another process"
    assert [line] = log |> String.split(["\r\n", "\n"]) |> Enum.filter(&String.contains?(&1, "Test: line"))

    assert [_, date, time] =
             Regex.run(~r/^(\d{4}-\d\d-\d\d) (\d\d:\d\d:\d\d\.\d{3}) \[info\] Test: line$/, line)

    stamp = NaiveDateTime.from_iso8601!(date <> " " <> time)
    now = Clock.system_time(:second) |> DateTime.from_unix!() |> DateTime.to_naive()
    assert abs(NaiveDateTime.diff(now, stamp)) <= 5
  end
end
