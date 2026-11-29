defmodule Atlas.Control.RegionTreeTest do
  use ExUnit.Case, async: true
  alias Atlas.Control.RegionTree

  @catalog [
    %{name: "europe", parent: nil},
    %{name: "germany", parent: "europe"},
    %{name: "berlin", parent: "germany"},
    %{name: "loop-a", parent: "loop-b"},
    %{name: "loop-b", parent: "loop-a"}
  ]

  test "a region is within itself and every ancestor, not its siblings or children" do
    assert RegionTree.within?("berlin", "germany", @catalog)
    assert RegionTree.within?("berlin", "europe", @catalog)
    assert RegionTree.within?("berlin", "berlin", @catalog)
    refute RegionTree.within?("germany", "berlin", @catalog)
    refute RegionTree.within?("berlin", "nowhere", @catalog)
  end

  test "a precomputed within list replaces the parent chain" do
    catalog = [%{name: "aachen", parent: "germany", within: ["europe"]} | @catalog]
    refute RegionTree.within?("aachen", "germany", catalog)
    assert RegionTree.within?("aachen", "europe", catalog)
    assert RegionTree.within?("aachen", "aachen", catalog)
  end

  test "a parent cycle in a malformed catalog terminates" do
    refute RegionTree.within?("loop-a", "germany", @catalog)
  end
end
