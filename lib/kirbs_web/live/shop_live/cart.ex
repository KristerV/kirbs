defmodule KirbsWeb.ShopLive.Cart do
  @moduledoc """
  The shopping cart `/ostukorv`: what is held and for how long (each item its own hour from
  when it was added, with a countdown per row), remove buttons and the way on to `/checkout`. The cart itself is `@cart` from
  `KirbsWeb.LiveCart`, so it follows other tabs and clears itself when the hold ends.
  """
  use KirbsWeb, :live_view

  alias Kirbs.Services.Orders.RemoveFromCart
  alias KirbsWeb.LiveCart
  alias KirbsWeb.Shop.Labels

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Ostukorv | Kirbs")
     |> assign(:meta, %{robots: "noindex,nofollow"})}
  end

  def handle_event("remove", %{"item-id" => item_id}, socket) do
    case RemoveFromCart.run(socket.assigns.cart_key, item_id) do
      {:ok, cart} ->
        {:noreply, LiveCart.put_cart(socket, cart)}

      {:error, _} ->
        {:noreply, socket |> LiveCart.reload() |> put_flash(:error, "Eemaldamine ebaõnnestus")}
    end
  end

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} meta_pixel_id={@meta_pixel_id} cart={@cart}>
      <div id="cart" class="mx-auto max-w-5xl">
        <h1 class="font-[ui-rounded,'Nunito',system-ui,sans-serif] text-3xl font-black tracking-tight text-stone-900 sm:text-4xl">
          Ostukorv
        </h1>

        <%= if @cart do %>
          <div
            id="cart-hold"
            class="mt-5 flex items-start gap-3 rounded-2xl bg-orange-100/70 px-5 py-4 text-orange-900"
          >
            <.icon name="hero-clock" class="mt-0.5 size-6 shrink-0 text-orange-500" />
            <p class="leading-snug">
              <span class="font-bold">
                Esimene ese vabaneb
                <Layouts.countdown
                  id="cart-countdown"
                  deadline={@cart.reserved_until}
                  class="data-[low=true]:text-red-600"
                /> pärast
              </span>
              <span class="block text-sm text-orange-800/80">
                Hoiame iga eset sinu jaoks 1 tund alates selle lisamisest. Kui aeg saab läbi,
                läheb ese tagasi poodi.
              </span>
            </p>
          </div>

          <div class="mt-8 grid gap-8 lg:grid-cols-[minmax(0,1fr)_22rem]">
            <ul id="cart-items" class="space-y-3">
              <li
                :for={oi <- @cart.order_items}
                id={"cart-item-#{oi.item_id}"}
                class="group flex items-center gap-4 rounded-3xl border border-orange-100 bg-white p-3 pr-4 transition hover:border-orange-200 sm:p-4"
              >
                <.link
                  navigate={~p"/p/#{oi.item.slug}"}
                  class="size-20 shrink-0 overflow-hidden rounded-2xl bg-orange-100/60 sm:size-24"
                >
                  <img
                    :if={List.first(oi.item.images)}
                    src={~p"/img/320/#{List.first(oi.item.images).id}"}
                    alt=""
                    class="size-full object-cover transition duration-300 group-hover:scale-105"
                  />
                </.link>
                <div class="min-w-0 flex-1">
                  <.link
                    navigate={~p"/p/#{oi.item.slug}"}
                    class="font-bold leading-snug text-stone-800 transition-colors hover:text-orange-600"
                  >
                    {oi.title}
                  </.link>
                  <p class="mt-1 font-black text-stone-900">{Labels.cents(oi.price_cents)}</p>
                  <p class="mt-1 flex items-center gap-1 text-xs font-semibold text-stone-500">
                    <.icon name="hero-clock-micro" class="size-3.5" /> hoitud veel
                    <Layouts.countdown
                      id={"hold-#{oi.item_id}"}
                      deadline={oi.held_until || @cart.reserved_until}
                      class="min-w-0 text-left data-[low=true]:text-red-600"
                    />
                  </p>
                </div>
                <button
                  id={"remove-#{oi.item_id}"}
                  type="button"
                  phx-click="remove"
                  phx-value-item-id={oi.item_id}
                  aria-label="Eemalda"
                  class="rounded-full p-2 text-stone-400 transition hover:bg-red-50 hover:text-red-600"
                >
                  <.icon name="hero-trash" class="size-5" />
                </button>
              </li>
            </ul>

            <aside id="cart-summary" class="lg:sticky lg:top-24 lg:self-start">
              <div class="rounded-3xl border border-orange-100 bg-white p-5 sm:p-6">
                <dl class="space-y-2 text-sm">
                  <div class="flex justify-between">
                    <dt class="text-stone-500">Tooted ({length(@cart.order_items)})</dt>
                    <dd id="cart-items-total" class="font-semibold">
                      {Labels.cents(@cart.items_total_cents)}
                    </dd>
                  </div>
                  <div class="flex justify-between">
                    <dt class="text-stone-500">Tarne</dt>
                    <dd class="text-stone-400">valid vormistamisel</dd>
                  </div>
                  <div class="flex justify-between border-t border-orange-100 pt-3 text-base">
                    <dt class="font-black text-stone-900">Kokku</dt>
                    <dd class="font-black text-stone-900">
                      {Labels.cents(@cart.items_total_cents)} + tarne
                    </dd>
                  </div>
                </dl>
                <.link
                  navigate={~p"/checkout"}
                  id="to-checkout"
                  class="mt-6 flex w-full items-center justify-center gap-2 rounded-full bg-orange-500 px-6 py-3 font-extrabold text-white shadow-lg shadow-orange-500/30 transition hover:-translate-y-0.5 hover:bg-orange-600"
                >
                  Vormista tellimus <.icon name="hero-arrow-right-micro" class="size-5" />
                </.link>
                <.link
                  navigate={~p"/"}
                  id="continue-shopping"
                  class="mt-3 block text-center text-sm font-semibold text-stone-500 transition-colors hover:text-orange-600"
                >
                  Jätka ostlemist
                </.link>
              </div>
            </aside>
          </div>
        <% else %>
          <div id="cart-empty" class="mx-auto max-w-lg py-16 text-center">
            <.icon name="hero-shopping-bag" class="mx-auto size-12 text-orange-300" />
            <p class="mt-4 text-xl font-black text-stone-900">Ostukorv on tühi</p>
            <p class="mt-2 text-stone-500">
              Lisatud esemeid hoiame 1 tund. Kui see aeg sai läbi, on need jälle poes.
            </p>
            <.link
              navigate={~p"/"}
              id="back-to-shop"
              class="mt-6 inline-flex items-center justify-center gap-2 rounded-full bg-orange-500 px-6 py-3 font-extrabold text-white shadow-lg shadow-orange-500/30 transition hover:-translate-y-0.5 hover:bg-orange-600"
            >
              Vaata tooteid
            </.link>
          </div>
        <% end %>
      </div>
    </Layouts.app>
    """
  end
end
