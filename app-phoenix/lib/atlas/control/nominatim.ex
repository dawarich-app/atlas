defmodule Atlas.Control.Nominatim do
  @moduledoc "Select the external mirror or an explicitly enabled Atlas Compose service."

  alias Atlas.Control.Service
  alias Atlas.{Repo, Settings}

  def managed? do
    System.get_env("ATLAS_MANAGE_NOMINATIM") == "true" and
      String.trim(System.get_env("NOMINATIM_URL", "")) == ""
  end

  def url do
    if managed?() do
      if Repo.get_by(Service, name: "nominatim", enabled: true), do: "http://nominatim:8080"
    else
      Settings.nominatim_url()
    end
  end
end
