defmodule AtlasWeb.BasemapAssetsTest do
  # Not async: writes a probe file into the shared priv/basemap directory.
  use AtlasWeb.ConnCase, async: false

  # A PMTiles style asks Atlas, not protomaps.github.io, for glyph ranges whose
  # font stack contains spaces. The real files come from
  # scripts/fetch-basemap-assets.sh, which tests do not run.
  test "glyph ranges are served from priv/basemap at /basemap", %{conn: conn} do
    dir = Application.app_dir(:atlas, "priv/basemap/fonts/Probe Sans Regular")
    File.mkdir_p!(dir)
    File.write!(Path.join(dir, "0-255.pbf"), "glyphs")
    on_exit(fn -> File.rm_rf!(dir) end)

    conn = get(conn, "/basemap/fonts/Probe%20Sans%20Regular/0-255.pbf")

    assert conn.status == 200
    assert conn.resp_body == "glyphs"
  end
end
