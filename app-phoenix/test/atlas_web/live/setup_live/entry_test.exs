defmodule AtlasWeb.SetupLive.EntryTest do
  use ExUnit.Case, async: true
  alias AtlasWeb.SetupLive.Entry

  @catalog [
    %{name: "germany", parent: nil, within: []},
    %{name: "berlin", parent: "germany", within: ["germany"]}
  ]

  defp draft(regions, step \\ 2), do: %{"regions" => regions, "step" => step}

  test "an install in progress wins over ?step=, a failed one only without it" do
    assert Entry.step(%{"status" => "starting"}, %{"step" => "1"}, draft(["berlin"])) == 3
    assert Entry.step(%{"status" => "failed"}, %{"step" => "1"}, draft(["berlin"])) == 1
    assert Entry.step(%{"status" => "failed"}, %{}, draft(["berlin"])) == 3
    assert Entry.step(%{"status" => "complete"}, %{}, draft(["berlin"], 3)) == 3
  end

  test "without an install the wizard reopens on What, or on Where with nothing picked" do
    assert Entry.step(nil, %{}, draft(["berlin"], 4)) == 2
    assert Entry.step(nil, %{}, draft(["berlin"], 1)) == 1
    assert Entry.step(nil, %{}, draft([], 2)) == 1
  end

  test "the shown draft drops unknown and covered picks, whatever the job" do
    assert Entry.draft(draft(["berlin", "gone", "germany"]), nil, @catalog)["regions"] == [
             "germany"
           ]

    assert Entry.draft(draft(["gone", "berlin"]), %{"status" => "failed"}, @catalog)["regions"] ==
             ["berlin"]

    assert Entry.draft(%{"step" => 1}, nil, @catalog)["regions"] == []
    assert Entry.draft(%{"regions" => nil}, nil, @catalog)["regions"] == []
  end
end
