defmodule Replay.Unbuilt do
  @moduledoc """
  Stand-in packet modules for packets the harness masks or maps before their issue defines them in `lib/proto/`.
  The issue that defines a packet replaces the stand-in in `Replay.Masks` and deletes it here; a test of
  `test/replay/harness_test.exs` fails while a stand-in and a registered packet share an opcode.
  """

  @doc "All stand-in modules."
  @spec all() :: [module()]
  def all, do: []
end
