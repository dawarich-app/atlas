defmodule AtlasWeb.Schemas.AutoUpdatesResponse do
  @moduledoc false
  require OpenApiSpex
  alias OpenApiSpex.Schema

  @date %Schema{type: :string, format: :"date-time", nullable: true}
  @image %Schema{
    type: :object,
    nullable: true,
    required: ~w(enabled cron zone last_updated_at last_checked_at last_status)a,
    properties: %{
      enabled: %Schema{type: :boolean},
      cron: %Schema{type: :string, nullable: true},
      zone: %Schema{type: :string, enum: ["UTC"]},
      last_updated_at: @date,
      last_checked_at: @date,
      last_status: %Schema{
        type: :string,
        nullable: true,
        enum: ["running", "success", "failure", nil]
      }
    }
  }
  @timing %Schema{
    type: :object,
    required: [:kind],
    properties: %{
      kind: %Schema{type: :string, enum: ~w(continuous hourly daily weekly first_weekday monthly)},
      day: %Schema{type: :string},
      at: %Schema{
        type: :string,
        description: "HH:MM. For hourly jobs 00:MM means minute MM of every hour."
      },
      zone: %Schema{type: :string, enum: ["UTC", "Europe/Berlin"]}
    }
  }
  @dataset %Schema{
    type: :object,
    required:
      ~w(publication_mode max_age_seconds max_verify_seconds schedules sync_status health running_since last_verified_at last_updated_at last_change_observed_at last_checked_at refresh_ok)a,
    properties: %{
      publication_mode: %Schema{type: :string, nullable: true, enum: ["automatic", "manual", nil]},
      max_verify_seconds: %Schema{type: :integer, nullable: true},
      max_age_seconds: %Schema{type: :integer, nullable: true},
      schedules: %Schema{type: :object, additionalProperties: @timing},
      running_since: @date,
      last_verified_at: @date,
      health: %Schema{
        type: :string,
        enum: [
          "Updating",
          "Missing",
          "Collector overdue",
          "Verification overdue",
          "Failed",
          "Stale",
          "Healthy"
        ]
      },
      sync_status: %Schema{
        type: :string,
        enum: ["Applied", "Pending sync", "Sync overdue", "Awaiting first sync"]
      },
      last_updated_at: @date,
      last_checked_at: @date,
      last_change_observed_at: @date,
      refresh_ok: %Schema{type: :boolean, nullable: true}
    }
  }
  @tool %Schema{
    type: :object,
    required: [:image, :datasets],
    properties: %{
      image: @image,
      local_transit: %Schema{
        type: :object,
        properties: %{
          enabled: %Schema{type: :boolean},
          cron: %Schema{type: :string},
          zone: %Schema{type: :string},
          feeds: %Schema{
            type: :object,
            additionalProperties: %Schema{
              type: :object,
              properties: %{enabled: %Schema{type: :boolean}, last_updated_at: @date}
            }
          }
        }
      },
      datasets: %Schema{type: :object, additionalProperties: @dataset}
    }
  }

  OpenApiSpex.schema(%{
    title: "AutoUpdatesResponse",
    type: :object,
    required: [:data, :meta],
    properties: %{
      data: %Schema{
        type: :object,
        required: [:policy, :tools],
        properties: %{
          policy: %Schema{type: :string, enum: ~w(disabled configured unavailable)},
          tools: %Schema{type: :object, additionalProperties: @tool}
        }
      },
      meta: %Schema{
        type: :object,
        properties: %{timestamp: %Schema{type: :string, format: :"date-time"}}
      }
    }
  })
end
