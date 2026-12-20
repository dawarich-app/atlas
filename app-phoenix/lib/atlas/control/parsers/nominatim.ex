defmodule Atlas.Control.Parsers.Nominatim do
  @moduledoc "Track the managed import by phase. Nominatim does not report a global percentage."
  @behaviour Atlas.Control.Parser

  @impl true
  def init, do: %{phase: nil, progress: nil, ready: false, last_log_line: nil}

  @impl true
  def feed(line, acc) do
    phase = phase(line, acc.phase)
    ready = phase == "ready"

    result = %{
      acc
      | phase: phase,
        ready: ready,
        progress: if(ready, do: 1.0, else: 0.0),
        last_log_line: line
    }

    {result, result}
  end

  defp phase(line, previous) do
    cond do
      line =~ "Atlas Nominatim checking input" -> "checking input"
      line =~ "Reading OSM extract" -> "building database"
      line =~ "Starting indexing rank" -> "building index"
      line =~ "Checking indexing status" -> "checking database"
      line =~ "Warming database caches" -> "warming cache"
      line =~ "Application startup complete." -> "ready"
      line =~ ~r/Atlas Nominatim error:|FATAL:|ERROR:|Import failed/ -> "error"
      true -> previous
    end
  end
end
