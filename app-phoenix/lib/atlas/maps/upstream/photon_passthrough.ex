defmodule Atlas.Maps.Upstream.PhotonPassthrough do
  @moduledoc """
  Raw passthrough to the internal Photon service.

  Forwards the request's query string verbatim (preserving repeated keys like
  `osm_tag`) plus `Accept-Language` (Photon's fallback when `lang` is absent),
  and returns Photon's non-redirect status and body untouched — no
  normalization, no envelope. Consumed by `AtlasWeb.Api.V1.PhotonController`
  so external proxies (chibigeo) can offer a byte-faithful Photon API.
  """
  alias Atlas.Maps.Upstream.Client

  @paths %{search: "/api", structured: "/structured", reverse: "/reverse", status: "/status"}

  def forward(action, query_string, headers \\ []) when is_map_key(@paths, action) do
    base_url = System.get_env("PHOTON_URL") || "http://localhost:8001"
    timeout = Client.env_int("PHOTON_TIMEOUT", 10_000)
    open_timeout = Client.env_int("PHOTON_OPEN_TIMEOUT", 2_000)

    req =
      Req.new(
        base_url: base_url,
        connect_options: [timeout: open_timeout, protocols: [:http1]],
        receive_timeout: timeout,
        retry: false,
        redirect: false,
        decode_body: false,
        headers: [{"cache-control", "no-store"} | headers]
      )

    case Req.get(req, url: Map.fetch!(@paths, action) <> qs(query_string)) do
      {:ok, %Req.Response{status: status}} when status in 300..399 -> {:error, :redirect}
      {:ok, %Req.Response{status: status, body: body}} -> {:ok, %{status: status, body: body}}
      {:error, exception} -> {:error, exception}
    end
  end

  defp qs(""), do: ""
  defp qs(query_string), do: "?" <> query_string
end
