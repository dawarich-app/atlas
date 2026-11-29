defmodule AtlasWeb.SetupLive.Entry do
  @moduledoc "Where the setup wizard opens, and the draft it shows."
  alias Atlas.Control.RegionTree

  @doc """
  The draft as shown: regions that left the catalog or sit inside another pick
  are dropped, and saved with the next edit. Install shows the job's own draft.
  """
  def draft(draft, _job, catalog),
    do: Map.update(draft, "regions", [], &RegionTree.normalize(List.wrap(&1), catalog))

  @doc "The step to open on: a running or failed install wins over `?step=`."
  def step(job, params, draft) do
    status = job && job["status"]

    cond do
      status in ~w(preparing starting waiting) -> 3
      params["step"] in ~w(1 2) -> String.to_integer(params["step"])
      status == "failed" -> 3
      # Without an installation there is nothing to show on Install; drafts
      # from the old four-step wizard may also hold steps 3 and 4.
      job == nil and draft["regions"] == [] -> 1
      job == nil -> min(draft["step"], 2)
      true -> min(draft["step"], 3)
    end
  end
end
