defmodule TestRandomRing do
  @moduledoc """
  Test-only `Random.Source` for the replay of scenario 53: the ring draws of `Zone.Placement` for the two `&linkto`
  onto a blocked cell with a free one near. A ring of six gives its second point (ring 1: `&linkto RouN 7500 8450`
  arrives at the captured 7512 / 8429, index 2484), the ring of 60 its third (ring 20: `&linkto RouN 5000 8950`
  arrives at the captured 5258 / 8931, index 2913). Every other draw and `bytes/1` use `Random.Rand`. Required on the
  peers like `test_clock.ex`.
  """

  @behaviour Random.Source

  @impl Random.Source
  def uniform(6), do: 2
  def uniform(60), do: 3
  def uniform(n), do: Random.Rand.uniform(n)

  @impl Random.Source
  def bytes(n), do: Random.Rand.bytes(n)
end
