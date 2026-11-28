defmodule AtlasWeb do
  use Boundary,
    top_level?: true,
    deps: [
      Atlas,
      Atlas.Control,
      Atlas.Maps,
      Atlas.Settings,
      Phoenix,
      Phoenix.Controller,
      Phoenix.LiveView,
      Phoenix.PubSub,
      Plug
    ],
    exports: [Endpoint, Router]

  @moduledoc """
  The entrypoint for defining your web interface, such
  as controllers, components, channels, and so on.

  This can be used in your application as:

      use AtlasWeb, :controller
      use AtlasWeb, :html
      use AtlasWeb, :live_view
      use AtlasWeb, :live_component

  The definitions below will be executed for every controller,
  component, etc, so keep them short and clean, focused
  on imports, uses and aliases.

  Do NOT define functions inside the quoted expressions
  below. Instead, define additional modules and import
  those modules here.
  """

  def static_paths, do: ~w(assets fonts images regions favicon.ico icon.png icon.svg robots.txt)

  def router do
    quote do
      use Phoenix.Router, helpers: false

      # Import common connection and controller functions to use in pipelines
      import Plug.Conn
      import Phoenix.Controller
      import Phoenix.LiveView.Router
    end
  end

  def channel do
    quote do
      use Phoenix.Channel
    end
  end

  def controller do
    quote do
      use Phoenix.Controller, formats: [:html, :json]

      use Gettext, backend: AtlasWeb.Gettext

      import Plug.Conn

      unquote(verified_routes())
    end
  end

  def html do
    quote do
      use Phoenix.Component

      # Import convenience functions from controllers
      import Phoenix.Controller,
        only: [get_csrf_token: 0, view_module: 1, view_template: 1]

      # Include general helpers for rendering HTML
      unquote(html_helpers())
    end
  end

  def live_view do
    quote do
      use Phoenix.LiveView, layout: {AtlasWeb.Layouts, :app}

      unquote(html_helpers())
    end
  end

  def live_component do
    quote do
      use Phoenix.LiveComponent

      unquote(html_helpers())
    end
  end

  defp html_helpers do
    quote do
      # Translation
      use Gettext, backend: AtlasWeb.Gettext

      # HTML escaping functionality
      import Phoenix.HTML

      # Core UI components
      import AtlasWeb.CoreComponents

      # Inline Lucide icon helper (`icon/2`)
      import AtlasWeb.IconHelpers

      # Shortcut for generating JS commands
      alias Phoenix.LiveView.JS

      # Routes generation with the ~p sigil
      unquote(verified_routes())
    end
  end

  def verified_routes do
    quote do
      use Phoenix.VerifiedRoutes,
        endpoint: AtlasWeb.Endpoint,
        router: AtlasWeb.Router,
        statics: AtlasWeb.static_paths()
    end
  end

  @doc """
  When used, dispatch to the appropriate controller/live_view/etc.
  """
  defmacro __using__(which) when is_atom(which) do
    apply(__MODULE__, which, [])
  end
end
