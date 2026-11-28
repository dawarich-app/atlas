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

  attr :step, :integer, required: true

  @doc "Where → What → Install, with the current step marked."
  def progress(assigns) do
    ~H"""
    <ol class="flex flex-wrap items-center gap-2 text-sm" aria-label="Setup progress">
      <li
        :for={{title, n} <- [{"Where", 1}, {"What", 2}, {"Install", 3}]}
        aria-current={if @step == n, do: "step"}
        class={[
          "flex items-center gap-2 font-semibold",
          cond do
            @step == n -> "text-primary"
            @step > n -> "text-base-content"
            true -> "text-base-content/45"
          end
        ]}
      >
        <span :if={n > 1} aria-hidden="true" class="h-0.5 w-4 bg-base-300"></span>
        {n} {title}
      </li>
    </ol>
    """
  end

  @doc "The display-only globe beside the Where and What steps (drawn by the SetupGlobe hook)."
  def globe(assigns) do
    ~H"""
    <div
      id="setup-globe"
      phx-hook="SetupGlobe"
      phx-update="ignore"
      aria-hidden="true"
      class="mb-6 h-[200px] w-full lg:order-2 lg:mb-0 lg:aspect-square lg:h-auto"
    >
      <canvas class="block size-full touch-pan-y"></canvas>
    </div>
    """
  end

  def selected(names, regions),
    do: Enum.flat_map(names, fn name -> Enum.filter(regions, &(&1.name == name)) end)

  # "Berlin (city)" reads as "Berlin" in headings.
  def short(region), do: String.replace(region.label, ~r/\s*\(.*\)$/, "")

  @doc ~s(Region names for headings: "Berlin", "Berlin and London", "Berlin, London and 2 more".)
  def place_names([]), do: "your regions"
  def place_names([one]), do: short(one)
  def place_names([a, b]), do: "#{short(a)} and #{short(b)}"
  def place_names([a, b | rest]), do: "#{short(a)}, #{short(b)} and #{length(rest)} more"
end
