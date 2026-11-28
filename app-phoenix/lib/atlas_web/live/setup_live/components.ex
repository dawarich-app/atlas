defmodule AtlasWeb.SetupLive.Components do
  @moduledoc "Pieces shared by the setup wizard steps."
  use AtlasWeb, :html

  slot :inner_block, required: true

  def title(assigns) do
    ~H"""
    <h2 id="setup-step-title" tabindex="-1" class="text-2xl font-bold focus:outline-none sm:text-3xl">
      {render_slot(@inner_block)}
    </h2>
    """
  end

  def back(assigns) do
    ~H"""
    <button
      id="setup-back"
      phx-click={JS.push("back") |> JS.focus(to: "#setup-step-title")}
      class="btn btn-ghost"
    >
      Back
    </button>
    """
  end

  attr :error, :string, default: nil

  def error_line(assigns) do
    ~H"""
    <p :if={@error} role="alert" class="mt-4 text-sm text-error">{@error}</p>
    """
  end

  def selected(names, regions),
    do: Enum.flat_map(names, fn name -> Enum.filter(regions, &(&1.name == name)) end)

  # "Berlin (city)" reads as "Berlin" in headings.
  def short(region), do: String.replace(region.label, ~r/\s*\(.*\)$/, "")

  @doc "Region names for headings: \"Berlin\", \"Berlin and London\", \"Berlin, London and 2 more\"."
  def place_names([]), do: "your regions"
  def place_names([one]), do: short(one)
  def place_names([a, b]), do: "#{short(a)} and #{short(b)}"
  def place_names([a, b | rest]), do: "#{short(a)}, #{short(b)} and #{length(rest)} more"
end
