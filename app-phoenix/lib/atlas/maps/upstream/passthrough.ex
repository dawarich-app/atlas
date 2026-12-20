defmodule Atlas.Maps.Upstream.Passthrough do
  @moduledoc """
  Raw passthrough to an internal service (Valhalla, MOTIS, OTP, Nominatim), the counterpart
  of `Atlas.Maps.Upstream.PhotonPassthrough`.

  Sends the request on as it came and returns the service's status, body and
  content type untouched: no normalization, no envelope, the service's own
  errors. A service is `{env_prefix, default_url}`; `<PREFIX>_URL`,
  `<PREFIX>_TIMEOUT` and `<PREFIX>_OPEN_TIMEOUT` configure it.
  Optional services can pass the prefix and a validated `:base_url` directly.
  """
  alias Atlas.Maps.Upstream.Client

  def get(service, path, query_string, opts \\ []),
    do: request(service, [method: :get, url: path <> qs(query_string)] ++ opts)

  def post(service, path, body, content_type),
    do:
      request(service,
        method: :post,
        url: path,
        body: body,
        headers: [{"content-type", content_type}]
      )

  defp request({prefix, default_url}, opts) do
    url = System.get_env("#{prefix}_URL") || default_url
    request(prefix, Keyword.put(opts, :base_url, url))
  end

  defp request(prefix, opts) do
    req =
      Req.new(
        connect_options: [
          timeout: Client.env_int("#{prefix}_OPEN_TIMEOUT", 2_000),
          protocols: [:http1]
        ],
        receive_timeout: Client.env_int("#{prefix}_TIMEOUT", 15_000),
        retry: false,
        decode_body: false
      )

    case Req.request(req, opts) do
      {:ok, %Req.Response{status: status, body: body} = resp} ->
        content_type = resp |> Req.Response.get_header("content-type") |> List.first()
        {:ok, %{status: status, body: body, content_type: content_type}}

      {:error, exception} ->
        {:error, exception}
    end
  end

  defp qs(""), do: ""

  # Valhalla's docs put raw JSON in the query (`?json={"locations":…}`). The
  # HTTP client refuses `{`, `"` and spaces in a request target, so encode what
  # a query may not hold; already-encoded `%XX` and the service's own `=`/`&` stay.
  defp qs(query_string), do: "?" <> URI.encode(query_string, &query_char?/1)

  defp query_char?(char),
    do: char == ?% or URI.char_unreserved?(char) or char in ~c"!$&'()*+,;=:@/?"
end
