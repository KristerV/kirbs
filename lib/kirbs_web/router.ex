defmodule KirbsWeb.Router do
  use KirbsWeb, :router

  import Oban.Web.Router
  use AshAuthentication.Phoenix.Router

  import AshAuthentication.Plug.Helpers

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {KirbsWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :load_from_session
    # Must come after the current user is loaded. Any additional browser-facing pipeline
    # (e.g. a future :ad_landing one) needs both of these plugs too.
    plug AbFunnel.Plug.Visitor
    plug KirbsWeb.Plugs.CaptureUtm
    plug KirbsWeb.Plugs.CartKey
  end

  pipeline :api do
    plug :accepts, ["json"]
    plug :load_from_bearer
    plug :set_actor, :user
  end

  pipeline :admin do
    plug :browser
    plug :require_authenticated_user
  end

  defp require_authenticated_user(conn, _opts) do
    if Map.get(conn.assigns, :current_user) do
      conn
    else
      conn
      |> Phoenix.Controller.redirect(to: "/login")
      |> Plug.Conn.halt()
    end
  end

  scope "/", KirbsWeb do
    pipe_through :browser

    ash_authentication_live_session :public_routes,
      on_mount: [
        {KirbsWeb.LiveUserAuth, :live_user_optional},
        AbFunnel.LiveView,
        KirbsWeb.LiveTracking,
        KirbsWeb.LiveCart
      ] do
      live "/", ShopLive.Index, :index
      live "/k/*path", ShopLive.Index, :category
      live "/p/:slug", ShopLive.Show, :show
      live "/ostukorv", ShopLive.Cart, :show
      live "/checkout", ShopLive.Checkout, :show
      live "/order/:token", ShopLive.Order, :show
      live "/saada", LandingLive.Index, :index
      live "/meist", AboutLive.Index, :index
      live "/uudised", BlogLive.Index, :index
      live "/tingimused", LegalLive.Terms, :show
      live "/tagastus", LegalLive.Returns, :show
      live "/privaatsus", LegalLive.Privacy, :show
    end

    ash_authentication_live_session :authenticated_routes,
      on_mount: [
        {KirbsWeb.LiveUserAuth, :live_user_required},
        AbFunnel.LiveView,
        KirbsWeb.LiveTracking
      ] do
      live "/dashboard", DashboardLive.Index, :index
      live "/bags", BagLive.Index, :index
      live "/bags/capture", BagLive.Capture, :capture
      live "/bags/:id", BagLive.Show, :show
      live "/items/:id", ItemLive.Show, :show
      live "/items/:id/split", ItemLive.Split, :split
      live "/review", ItemLive.Show, :review_index
      live "/upload", UploadLive.Index, :index
      live "/clients", ClientLive.Index, :index
      live "/clients/:id", ClientLive.Show, :show
      live "/payouts", PayoutLive.Index, :index
      live "/orders", OrdersLive.Index, :index
      live "/orders/:id", OrdersLive.Show, :show
      live "/notifications", NotificationsLive.Index, :index
      live "/warehouse-sales", WarehouseSalesLive.Index, :index
      live "/accounting", AccountingLive.Index, :index
      live "/settings", SettingsLive.Index, :index
      live "/backfill", BackfillLive.Index, :index
    end
  end

  # Public crawler/image endpoints (no session needed)
  scope "/", KirbsWeb do
    get "/img/:width/:id", ImageController, :show
    get "/sitemap.xml", SeoController, :sitemap
    get "/robots.txt", SeoController, :robots
    get "/muuda", PageController, :sell_redirect
  end

  scope "/", KirbsWeb do
    pipe_through :browser

    get "/uploads/:filename", PageController, :serve_upload
    auth_routes AuthController, Kirbs.Accounts.User, path: "/auth"
    sign_out_route AuthController

    # Remove these if you'd like to use your own authentication views
    sign_in_route path: "/login",
                  register_path: nil,
                  reset_path: "/reset",
                  auth_routes_prefix: "/auth",
                  on_mount: [{KirbsWeb.LiveUserAuth, :live_no_user}],
                  overrides: [
                    KirbsWeb.AuthOverrides,
                    Elixir.AshAuthentication.Phoenix.Overrides.DaisyUI
                  ]

    # Remove this if you do not want to use the reset password feature
    reset_route auth_routes_prefix: "/auth",
                overrides: [
                  KirbsWeb.AuthOverrides,
                  Elixir.AshAuthentication.Phoenix.Overrides.DaisyUI
                ]

    # Remove this if you do not use the confirmation strategy
    confirm_route Kirbs.Accounts.User, :confirm_new_user,
      auth_routes_prefix: "/auth",
      overrides: [KirbsWeb.AuthOverrides, Elixir.AshAuthentication.Phoenix.Overrides.DaisyUI]

    # Remove this if you do not use the magic link strategy.
    magic_sign_in_route(Kirbs.Accounts.User, :magic_link,
      auth_routes_prefix: "/auth",
      overrides: [KirbsWeb.AuthOverrides, Elixir.AshAuthentication.Phoenix.Overrides.DaisyUI]
    )
  end

  # Montonio webhooks + payment return: no session/CSRF, auth is the signed JWT.
  scope "/", KirbsWeb do
    post "/webhooks/montonio", MontonioWebhookController, :payment
    post "/webhooks/montonio/shipping", MontonioWebhookController, :shipping
    get "/checkout/montonio/return", MontonioReturnController, :show
  end

  # Other scopes may use custom stacks.
  # scope "/api", KirbsWeb do
  #   pipe_through :api
  # end

  # Admin routes - requires authentication
  import AshAdmin.Router
  import Phoenix.LiveDashboard.Router

  scope "/admin" do
    pipe_through :admin

    live_dashboard "/dashboard", metrics: KirbsWeb.Telemetry
    oban_dashboard("/oban")
    live "/ab", AbFunnel.AdminLive
    ash_admin "/"
  end

  # Enable Swoosh mailbox preview in development
  if Application.compile_env(:kirbs, :dev_routes) do
    scope "/dev" do
      pipe_through :browser

      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
