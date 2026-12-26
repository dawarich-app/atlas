defmodule Atlas.Maps.Search do
  @moduledoc """
  Forward geocoding and autocomplete.

  Resolves free-text queries to places through Photon, with Libpostal used to
  normalise the query and Placeholder to fill in coarse administrative context.
  """

  require Logger

  alias Atlas.Maps.{
    Place,
    Result,
    Upstream.Client,
    Upstream.Libpostal,
    Upstream.Photon,
    Upstream.Placeholder
  }

  def autocomplete(opts) do
    %{query: query, limit: limit} = opts
    lang = Map.get(opts, :lang)
    lat = Map.get(opts, :lat)
    lon = Map.get(opts, :lon)
    bbox = Map.get(opts, :bbox)

    photon_query = Libpostal.normalize(query) |> Map.fetch!(:query)

    case Photon.search(
           query: photon_query,
           limit: limit,
           lang: lang,
           lat: lat,
           lon: lon,
           bbox: bbox
         ) do
      {:ok, geojson} ->
        features = geojson |> normalize_features() |> enrich_features(lang)

        {:ok, %Result{features: features, upstream_status: "ok"}}

      {:error, %Client.Unavailable{} = e} ->
        Logger.warning("photon unavailable: #{Exception.message(e)}")
        {:error, e}

      {:error, %Client.BadResponse{} = e} ->
        Logger.warning("photon bad response: #{Exception.message(e)}")
        {:error, e}
    end
  end

  defp normalize_features(%{"features" => features}) when is_list(features),
    do: features |> Enum.map(&Place.from_photon_feature/1) |> Enum.reject(&is_nil/1)

  defp normalize_features(_), do: []

  # Avoid spawning a task per result when Photon supplied every locality.
  defp enrich_features(features, lang) do
    if Enum.all?(features, &complete_admin?/1) do
      features
    else
      features
      |> Task.async_stream(
        &enrich_with_placeholder(&1, lang),
        max_concurrency: 8,
        ordered: true,
        timeout: 3_000,
        on_timeout: :kill_task
      )
      |> Enum.map(fn
        {:ok, feature} -> feature
        {:exit, _} -> nil
      end)
      |> Enum.reject(&is_nil/1)
    end
  end

  defp complete_admin?(feature),
    do: Map.has_key?(feature.admin, :country) and Map.has_key?(feature.admin, :city)

  defp enrich_with_placeholder(feature, lang) do
    if complete_admin?(feature) do
      feature
    else
      case Placeholder.admin_for(text: to_string(feature.name), lang: lang) do
        nil -> feature
        placeholder_admin -> %{feature | admin: Map.merge(placeholder_admin, feature.admin)}
      end
    end
  end
end
