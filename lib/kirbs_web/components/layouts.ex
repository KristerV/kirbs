defmodule KirbsWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use KirbsWeb, :html

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  @doc """
  Renders the public storefront layout (header, footer, flash group).

  ## Examples

      <Layouts.app flash={@flash}>
        <h1>Content</h1>
      </Layouts.app>

  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://hexdocs.pm/phoenix/scopes.html)"

  attr :meta_pixel_id, :string, default: nil, doc: "Meta pixel id (`@meta_pixel_id`); nil = off"
  attr :cart, :map, default: nil, doc: "the open cart (`@cart` from `KirbsWeb.LiveCart`)"

  slot :inner_block, required: true

  def app(assigns) do
    ~H"""
    <div
      :if={@meta_pixel_id}
      id="meta-pixel"
      phx-hook="MetaPixel"
      data-pixel-id={@meta_pixel_id}
    >
    </div>
    <div id="shop-shell" class="min-h-screen bg-[#fffaf4] text-stone-800 antialiased">
      <header class="sticky top-0 z-30 border-b border-orange-100 bg-[#fffaf4]/90 backdrop-blur">
        <div class="mx-auto flex max-w-7xl items-center justify-between gap-4 px-4 py-3 sm:px-6 lg:px-8">
          <.link
            navigate={~p"/"}
            id="shop-logo"
            class="group flex items-baseline gap-2 font-[ui-rounded,'Nunito',system-ui,sans-serif]"
          >
            <span class="text-2xl font-black tracking-tight text-orange-500 transition-transform group-hover:-rotate-2">
              Kirbs
            </span>
            <span class="hidden text-xs font-medium uppercase tracking-[0.18em] text-stone-400 sm:inline">
              lastekaup
            </span>
          </.link>
          <nav class="flex items-center gap-1 text-sm font-semibold text-stone-600">
            <.link
              navigate={~p"/"}
              id="nav-shop"
              class="hidden rounded-full px-3 py-1.5 transition-colors hover:bg-orange-100 hover:text-orange-600 sm:inline-block"
            >
              Pood
            </.link>
            <.link
              navigate={~p"/meist"}
              id="nav-about"
              class="hidden rounded-full px-3 py-1.5 transition-colors hover:bg-orange-100 hover:text-orange-600 sm:inline-block"
            >
              Kuidas see töötab
            </.link>
            <.link
              navigate={~p"/saada"}
              id="nav-sell"
              class="whitespace-nowrap rounded-full bg-orange-500 px-4 py-1.5 text-white shadow-sm shadow-orange-500/30 transition hover:bg-orange-600"
            >
              Müü meiega
            </.link>
            <.cart_button cart={@cart} />
          </nav>
        </div>
      </header>

      <main class="mx-auto max-w-7xl px-4 py-8 sm:px-6 lg:px-8">
        {render_slot(@inner_block)}
      </main>

      <footer class="mt-16 border-t border-orange-100 bg-orange-50/60">
        <div class="mx-auto flex max-w-7xl flex-col gap-3 px-4 py-8 text-sm text-stone-500 sm:flex-row sm:items-center sm:justify-between sm:px-6 lg:px-8">
          <p>
            <span class="font-bold text-orange-500">Kirbs</span>
            &middot; kvaliteetsed kasutatud lasteriided uue elu ootel
          </p>
          <div class="flex flex-wrap gap-4">
            <.link navigate={~p"/saada"} class="transition-colors hover:text-orange-600">
              Müü oma riided
            </.link>
            <.link navigate={~p"/meist"} class="transition-colors hover:text-orange-600">
              Kuidas see töötab
            </.link>
            <.link navigate={~p"/uudised"} class="transition-colors hover:text-orange-600">
              Uudised
            </.link>
            <.link
              navigate={~p"/tingimused"}
              id="footer-terms"
              class="transition-colors hover:text-orange-600"
            >
              Müügitingimused
            </.link>
            <.link
              navigate={~p"/tagastus"}
              id="footer-returns"
              class="transition-colors hover:text-orange-600"
            >
              Tagastus
            </.link>
            <.link
              navigate={~p"/privaatsus"}
              id="footer-privacy"
              class="transition-colors hover:text-orange-600"
            >
              Privaatsus
            </.link>
            <button
              :if={@meta_pixel_id}
              type="button"
              id="footer-cookie-settings"
              phx-click={JS.dispatch("kirbs:open-consent", to: "#cookie-consent")}
              class="cursor-pointer transition-colors hover:text-orange-600"
            >
              Küpsiste seaded
            </button>
          </div>
        </div>
        <div class="mx-auto max-w-7xl border-t border-orange-100/70 px-4 py-4 sm:px-6 lg:px-8">
          <KirbsWeb.LegalComponents.company_details />
        </div>
      </footer>
    </div>

    <.cookie_banner :if={@meta_pixel_id} />
    <.flash_group flash={@flash} />
    """
  end

  @doc """
  Ad-cookie consent banner. Hidden until the CookieConsent hook finds no choice stored; the
  Meta pixel loads only after "Luban". Rendered only while a pixel is configured.
  """
  def cookie_banner(assigns) do
    ~H"""
    <div
      id="cookie-consent"
      phx-hook="CookieConsent"
      phx-update="ignore"
      role="dialog"
      aria-labelledby="cookie-consent-title"
      class="fixed inset-x-0 bottom-0 z-50 hidden translate-y-6 px-3 pb-3 opacity-0 transition duration-200 ease-out sm:px-6 sm:pb-6"
    >
      <div class="mx-auto max-w-3xl rounded-3xl border border-orange-100 bg-white p-6 shadow-[0_20px_60px_-15px_rgba(120,53,15,0.35)] sm:p-8">
        <div class="flex items-start gap-4">
          <span class="hidden size-12 shrink-0 items-center justify-center rounded-2xl bg-orange-100 text-orange-500 sm:flex">
            <.icon name="hero-sparkles" class="size-6" />
          </span>
          <div>
            <h2 id="cookie-consent-title" class="text-xl font-black tracking-tight text-stone-900">
              Kas lubad küpsiseid? Siis leiame rohkem ostjaid.
            </h2>
            <p class="mt-2 text-base leading-relaxed text-stone-600">
              Oleme väike pood ja iga reklaamieuro peab end ära tasuma. Kui lubad Meta (Facebooki)
              piksli, näeme, millised reklaamid toovad poodi ostjaid, ning nii jõuavad asjad
              kiiremini uude koju. Vajalikud küpsised töötavad igal juhul. Valikut saad hiljem
              muuta lehe jaluses.
              <.link
                navigate={~p"/privaatsus"}
                class="font-semibold text-orange-600 underline-offset-2 hover:underline"
              >
                Loe lähemalt
              </.link>
            </p>
          </div>
        </div>
        <div class="mt-6 grid grid-cols-2 gap-3 sm:ml-16">
          <button
            type="button"
            id="cookie-consent-deny"
            data-consent="denied"
            class="cursor-pointer rounded-2xl border border-stone-300 bg-white px-6 py-3.5 text-base font-bold text-stone-700 transition hover:border-stone-400 hover:bg-stone-50 active:scale-[0.98]"
          >
            Ei, aitäh
          </button>
          <button
            type="button"
            id="cookie-consent-accept"
            data-consent="granted"
            class="cursor-pointer rounded-2xl bg-orange-500 px-6 py-3.5 text-base font-bold text-white shadow-sm shadow-orange-500/30 transition hover:bg-orange-600 active:scale-[0.98]"
          >
            Luban
          </button>
        </div>
      </div>
    </div>
    """
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :cart, :map, default: nil

  @doc "Header cart link: item count and, while the cart is open, the oldest item's time left."
  def cart_button(assigns) do
    ~H"""
    <.link
      navigate={~p"/ostukorv"}
      id="header-cart"
      aria-label="Ostukorv"
      class={[
        "ml-1 flex items-center gap-1.5 rounded-full py-1.5 transition",
        if(@cart,
          do: "bg-stone-900 pl-3 pr-3.5 text-white shadow-sm hover:bg-stone-700",
          else: "px-2 text-stone-600 hover:bg-orange-100 hover:text-orange-600"
        )
      ]}
    >
      <.icon name="hero-shopping-bag" class="size-5" />
      <%= if @cart do %>
        <span id="header-cart-count" class="font-black">{length(@cart.order_items)}</span>
        <span class="text-white/40">·</span>
        <.countdown id="header-cart-countdown" deadline={@cart.reserved_until} />
      <% end %>
    </.link>
    """
  end

  attr :id, :string, required: true
  attr :deadline, DateTime, required: true
  attr :class, :string, default: nil

  @doc """
  m:ss until `deadline`, ticking in the browser (display only, the server enforces it). The DOM
  id includes the deadline so a restarted hold remounts the hook.
  """
  def countdown(assigns) do
    ~H"""
    <span
      id={"#{@id}-#{DateTime.to_unix(@deadline)}"}
      phx-hook="Countdown"
      phx-update="ignore"
      data-deadline={DateTime.to_iso8601(@deadline)}
      class={["inline-block min-w-10 text-center font-black tabular-nums", @class]}
    >
    </span>
    """
  end

  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title={gettext("We can't find the internet")}
        phx-disconnected={show(".phx-client-error #client-error") |> JS.remove_attribute("hidden")}
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong!")}
        phx-disconnected={show(".phx-server-error #server-error") |> JS.remove_attribute("hidden")}
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  Provides dark vs light theme toggle based on themes defined in app.css.

  See <head> in root.html.heex which applies the theme before page load.
  """
  def theme_toggle(assigns) do
    ~H"""
    <div class="card relative flex flex-row items-center border-2 border-base-300 bg-base-300 rounded-full">
      <div class="absolute w-1/3 h-full rounded-full border-1 border-base-200 bg-base-100 brightness-200 left-0 [[data-theme=light]_&]:left-1/3 [[data-theme=dark]_&]:left-2/3 transition-[left]" />

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="system"
      >
        <.icon name="hero-computer-desktop-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="light"
      >
        <.icon name="hero-sun-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="dark"
      >
        <.icon name="hero-moon-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>
    </div>
    """
  end
end
