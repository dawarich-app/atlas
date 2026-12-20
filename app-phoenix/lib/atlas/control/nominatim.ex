defmodule Atlas.Control.Nominatim do
  @moduledoc "Select the external mirror or an explicitly enabled Atlas Compose service."

  alias Atlas.Control.Service
  alias Atlas.{Repo, Settings}

  def managed? do
    System.get_env("ATLAS_MANAGE_NOMINATIM") == "true" and
      String.trim(System.get_env("NOMINATIM_URL", "")) == ""
  end

  def validate_input(path) do
    case System.cmd("osmium", ["fileinfo", "-e", "-g", "data.count.nodes", path],
           stderr_to_stdout: true
         ) do
      {count, 0} -> Regex.match?(~r/^[1-9][0-9]*$/, String.trim(count))
      _ -> false
    end
  end

  def url do
    if managed?() do
      if Repo.get_by(Service, name: "nominatim", enabled: true), do: "http://nominatim:8080"
    else
      Settings.nominatim_url()
    end
  end
end
