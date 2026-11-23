defmodule KirbsWeb.ShopLive.Checkout do
  @moduledoc """
  Cart checkout `/checkout`.

  Checks out the browser's cart (`@cart` from `KirbsWeb.LiveCart`, items already held by
  `Kirbs.Services.Orders.AddToCart`). The buyer fills in contact and delivery, then submits
  (`Order.submit`, hold extended for the payment) and is sent to Montonio to pay. Shipping is
  priced by Montonio (`Rates`) for all items together when the form is shown.

  Funnel tracking: `checkout_started` when the form is first shown, `identify_by_email` once
  the buyer typed a valid email.
  """
  use KirbsWeb, :live_view

  alias Kirbs.Montonio.Config, as: MontonioConfig
  alias Kirbs.Orders.CartUpdates
  alias Kirbs.Resources.Order
  alias Kirbs.Services.Orders.PruneCart
  alias KirbsWeb.LiveCart
  alias Kirbs.Services.Orders.StartMontonioPayment
  alias Kirbs.Shipping.{PickupPoints, Rates}
  alias KirbsWeb.Shop.Labels
  alias KirbsWeb.Track

  @email ~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:order, nil)
     |> assign(
       :phase,
       if(MontonioConfig.configured?(), do: :loading, else: :unavailable_payments)
     )
     |> assign(:rate_options, [])
     |> assign(:form, nil)
     |> assign(:delivery_method, nil)
     |> assign(:pickup_points, [])
     |> assign(:point_search, "")
     |> assign(:identified_email, nil)
     |> assign(:page_title, "Vormista tellimus | Kirbs")
     |> assign(:meta, %{robots: "noindex,nofollow"})}
  end

  # The disconnected render only shows the skeleton; prices are fetched on the connected mount.
  def handle_params(_params, _uri, socket) do
    cond do
      not connected?(socket) -> {:noreply, socket}
      socket.assigns.phase != :loading -> {:noreply, socket}
      socket.assigns.cart -> {:noreply, show_form(socket, socket.assigns.cart)}
      true -> {:noreply, assign(socket, :phase, :empty)}
    end
  end

  def handle_event("validate", %{"checkout" => params} = all, socket) do
    params = reset_point_on_method_change(params, socket)
    form = AshPhoenix.Form.validate(socket.assigns.form, params)

    {:noreply,
     socket
     |> assign(:point_search, search_text(all))
     |> assign_form(form)
     |> assign_delivery(params["delivery_method"])
     |> maybe_identify(params["buyer_email"])}
  end

  def handle_event("submit", %{"checkout" => params}, socket) do
    params = reset_point_on_method_change(params, socket)

    if ran_out?(socket.assigns.cart),
      do: {:noreply, drop_run_out_items(socket, params)},
      else: submit(socket, params)
  end

  defp submit(socket, params) do
    case AshPhoenix.Form.submit(socket.assigns.form, params: params) do
      {:ok, order} ->
        # the cart is now an order awaiting payment: clear the header in every tab
        CartUpdates.broadcast(socket.assigns.cart_key, nil)
        {:noreply, socket |> maybe_identify(order.buyer_email) |> pay_with_montonio(order)}

      {:error, form} ->
        {:noreply, socket |> assign_form(form) |> assign_delivery(params["delivery_method"])}
    end
  end

  # --- order lifecycle ----------------------------------------------------

  defp ran_out?(cart), do: DateTime.compare(cart.reserved_until, DateTime.utc_now()) != :gt

  # The oldest item's hour ended before the page timer pruned it: drop it now and let the buyer
  # confirm the rest (new totals and shipping) rather than failing the whole submit.
  defp drop_run_out_items(socket, params) do
    case PruneCart.run(socket.assigns.cart) do
      {:ok, %Order{} = cart} ->
        socket
        |> LiveCart.put_cart(cart)
        |> show_form(cart)
        |> then(&assign_form(&1, AshPhoenix.Form.validate(&1.assigns.form, params)))
        |> assign_delivery(params["delivery_method"])
        |> put_flash(
          :error,
          "Mõne eseme hoidmisaeg sai läbi ja see eemaldati. Kontrolli tellimust."
        )

      _ ->
        LiveCart.put_cart(socket, nil)
    end
  end

  # On any failure the service has already cancelled the order (items released): show the
  # error with a way to start over rather than leaving an unpayable reservation behind.
  defp pay_with_montonio(socket, order) do
    case StartMontonioPayment.run(order) do
      {:ok, payment_url} -> redirect(socket, external: payment_url)
      {:error, _reason} -> assign(socket, :phase, :payment_failed)
    end
  end

  defp show_form(socket, cart) do
    items = Enum.map(cart.order_items, & &1.item)

    case Rates.options(items) do
      {:ok, options} ->
        socket
        |> assign(:order, cart)
        |> assign(:rate_options, options)
        |> assign(:phase, :form)
        |> assign_form(AshPhoenix.Form.for_update(cart, :submit, as: "checkout"))
        |> Track.event(:checkout_started, cart_meta(cart))

      {:error, _reason} ->
        assign(socket, :phase, :unavailable_shipping)
    end
  end

  # --- form helpers -------------------------------------------------------

  defp assign_form(socket, form), do: assign(socket, :form, to_form(form))

  @max_points 50

  defp assign_delivery(socket, method) do
    method = parse_method(method)

    socket
    |> assign(:delivery_method, method)
    |> assign(
      :pickup_points,
      points_for(method, socket.assigns.point_search, selected_point(socket))
    )
  end

  defp selected_point(socket), do: socket.assigns.form[:pickup_point_id].value

  defp points_for(nil, _search, _selected), do: []

  defp points_for(method, search, selected) do
    carrier = Rates.carrier(method)
    points = PickupPoints.list(carrier, search, @max_points)
    with_selected(points, carrier, selected)
  end

  # Keep the chosen point in the list even when the search no longer matches it.
  defp with_selected(points, _carrier, selected) when selected in [nil, ""], do: points

  defp with_selected(points, carrier, selected) do
    if Enum.any?(points, &(&1.id == selected)) do
      points
    else
      case PickupPoints.get(carrier, selected) do
        {:ok, point} -> [point | points]
        :error -> points
      end
    end
  end

  defp search_text(all), do: all |> Map.get("point_search", "") |> String.trim()

  defp parse_method(value) when is_binary(value) do
    Enum.find(Rates.methods(), &(Atom.to_string(&1) == value))
  end

  defp parse_method(_), do: nil

  # A point id from another carrier is meaningless: clear it when the method changes.
  defp reset_point_on_method_change(params, socket) do
    if parse_method(params["delivery_method"]) != socket.assigns.delivery_method do
      Map.put(params, "pickup_point_id", "")
    else
      params
    end
  end

  defp maybe_identify(socket, email) when is_binary(email) do
    email = String.trim(email)

    if Regex.match?(@email, email) and socket.assigns.identified_email != email do
      AbFunnel.identify_by_email(socket, email)
      assign(socket, :identified_email, email)
    else
      socket
    end
  end

  defp maybe_identify(socket, _), do: socket

  defp cart_meta(cart) do
    %{
      content_ids: Enum.map(cart.order_items, & &1.item_id),
      content_name: cart.order_items |> Enum.map(& &1.title) |> Enum.join(", "),
      num_items: length(cart.order_items),
      value: cart.items_total_cents / 100,
      currency: "EUR"
    }
  end

  defp shipping_cents(nil, _options), do: nil

  defp shipping_cents(method, options) do
    case List.keyfind(options, method, 0) do
      {_method, _label, cents} -> cents
      nil -> nil
    end
  end

  defp total_cents(cart, method, options),
    do: cart.items_total_cents + (shipping_cents(method, options) || 0)

  # --- view ---------------------------------------------------------------

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} meta_pixel_id={@meta_pixel_id} cart={@cart}>
      <%= case {@phase, @cart} do %>
        <% {:loading, _} -> %>
          <.state_card
            id="checkout-loading"
            icon="hero-clock"
            title="Arvutame tarnehinda..."
            text="Üks hetk."
          />
        <% {:empty, _} -> %>
          <.state_card
            id="checkout-empty"
            icon="hero-shopping-bag"
            title="Ostukorv on tühi"
            text="Lisatud esemeid hoiame 1 tund. Kui see aeg sai läbi, on need jälle poes."
          >
            <.link navigate={~p"/"} id="back-to-shop" class={primary_button()}>
              Vaata tooteid
            </.link>
          </.state_card>
        <% {:payment_failed, _} -> %>
          <.state_card
            id="checkout-payment-failed"
            icon="hero-exclamation-triangle"
            title="Makse alustamine ebaõnnestus"
            text="Maksekeskkonnaga ei õnnestunud ühendust luua. Esemed läksid tagasi poodi, proovi uuesti."
          >
            <.link navigate={~p"/"} id="back-to-shop" class={primary_button()}>
              Tagasi poodi
            </.link>
          </.state_card>
        <% {:unavailable_payments, _} -> %>
          <.state_card
            id="checkout-unavailable-payments"
            icon="hero-wrench-screwdriver"
            title="Makseviis ei ole hetkel saadaval"
            text="Tellimusi ei saa praegu esitada. Proovi hiljem uuesti."
          >
            <.link navigate={~p"/ostukorv"} id="back-to-cart" class={primary_button()}>
              Tagasi ostukorvi
            </.link>
          </.state_card>
        <% {:unavailable_shipping, _} -> %>
          <.state_card
            id="checkout-unavailable-shipping"
            icon="hero-exclamation-triangle"
            title="Tarne hinda ei õnnestunud arvutada"
            text="Esemed on endiselt sinu ostukorvis. Proovi hetke pärast uuesti."
          >
            <.link navigate={~p"/checkout"} id="retry-checkout" class={primary_button()}>
              Proovi uuesti
            </.link>
          </.state_card>
        <% {:form, nil} -> %>
          <.state_card
            id="checkout-expired"
            icon="hero-clock"
            title="Aeg sai läbi"
            text="Hoidsime iga eset 1 tund. Lisa need uuesti ostukorvi, kui need on veel saadaval."
          >
            <.link navigate={~p"/"} id="back-to-shop" class={primary_button()}>
              Tagasi poodi
            </.link>
          </.state_card>
        <% {:form, _cart} -> %>
          {render_form(assigns)}
      <% end %>
    </Layouts.app>
    """
  end

  defp render_form(assigns) do
    ~H"""
    <div id="checkout" class="mx-auto max-w-5xl">
      <.link
        navigate={~p"/ostukorv"}
        id="back-to-cart"
        class="text-sm font-semibold text-stone-500 transition-colors hover:text-orange-600"
      >
        <.icon name="hero-arrow-left-micro" class="size-4" /> Tagasi ostukorvi
      </.link>

      <div class="mt-3 flex flex-wrap items-end justify-between gap-3">
        <h1 class="font-[ui-rounded,'Nunito',system-ui,sans-serif] text-3xl font-black tracking-tight text-stone-900 sm:text-4xl">
          Vormista tellimus
        </h1>
        <p
          id="reservation-timer"
          class="flex items-center gap-2 rounded-full bg-orange-100 px-4 py-1.5 text-sm font-bold text-orange-700"
        >
          <.icon name="hero-clock" class="size-4" /> Esimene ese vabaneb
          <Layouts.countdown
            id="countdown"
            deadline={@cart.reserved_until}
            class="data-[low=true]:text-red-600"
          /> pärast
        </p>
      </div>

      <.form
        for={@form}
        id="checkout-form"
        phx-change="validate"
        phx-submit="submit"
        class="mt-8 grid gap-8 lg:grid-cols-[minmax(0,1fr)_22rem]"
      >
        <div class="space-y-8">
          <section class="rounded-3xl border border-orange-100 bg-white p-5 sm:p-7">
            <h2 class="text-lg font-black text-stone-900">1. Sinu andmed</h2>
            <div class="mt-4 grid gap-x-4 sm:grid-cols-2">
              <.input
                field={@form[:buyer_name]}
                label="Nimi"
                autocomplete="name"
                class={field_class()}
                error_class={field_error_class()}
                phx-debounce="300"
              />
              <.input
                field={@form[:buyer_phone]}
                type="tel"
                label="Telefon"
                autocomplete="tel"
                class={field_class()}
                error_class={field_error_class()}
                phx-debounce="300"
              />
              <div class="sm:col-span-2">
                <.input
                  field={@form[:buyer_email]}
                  type="email"
                  label="E-post"
                  autocomplete="email"
                  class={field_class()}
                  error_class={field_error_class()}
                  phx-debounce="blur"
                />
              </div>
            </div>
          </section>

          <section class="rounded-3xl border border-orange-100 bg-white p-5 sm:p-7">
            <h2 class="text-lg font-black text-stone-900">2. Kättesaamine</h2>
            <div id="delivery-options" class="mt-4 grid gap-3">
              <label
                :for={{method, label, cents} <- @rate_options}
                id={"delivery-#{method}"}
                class={[
                  "flex cursor-pointer items-center gap-4 rounded-2xl border-2 px-4 py-3.5 transition",
                  if(@delivery_method == method,
                    do: "border-orange-500 bg-orange-50",
                    else: "border-stone-200 hover:border-orange-300"
                  )
                ]}
              >
                <input
                  type="radio"
                  name={@form[:delivery_method].name}
                  value={method}
                  checked={@delivery_method == method}
                  class="size-4 accent-orange-500"
                />
                <span class="flex-1 font-bold text-stone-800">{label}</span>
                <span class="font-black text-stone-900">{Labels.cents(cents)}</span>
              </label>
            </div>
            <p
              :if={delivery_error?(@form)}
              id="delivery-error"
              class="mt-2 text-sm font-semibold text-red-600"
            >
              Vali kättesaamise viis
            </p>

            <div
              :if={@delivery_method}
              id="pickup-point"
              class="mt-5"
            >
              <label for="point-search" class="mb-1 block text-sm font-semibold text-stone-700">
                Otsi pakiautomaati
              </label>
              <input
                id="point-search"
                type="search"
                name="point_search"
                value={@point_search}
                placeholder="Linn, tänav või keskuse nimi"
                autocomplete="off"
                phx-debounce="250"
                class={[field_class(), "mb-3"]}
              />
              <p
                :if={@pickup_points == []}
                id="no-pickup-points"
                class="mb-3 text-sm font-semibold text-stone-500"
              >
                Sobivaid pakiautomaate ei leitud
              </p>
              <.input
                field={@form[:pickup_point_id]}
                type="select"
                label="Pakiautomaat"
                prompt="Vali pakiautomaat"
                options={for p <- @pickup_points, do: {"#{p.name} (#{p.address})", p.id}}
                class={field_class()}
                error_class={field_error_class()}
              />
            </div>
          </section>

          <section class="rounded-3xl border border-orange-100 bg-white p-5 sm:p-7">
            <h2 class="text-lg font-black text-stone-900">3. Makse</h2>
            <p id="payment-info" class="mt-4 flex items-start gap-3 text-stone-700">
              <.icon name="hero-credit-card" class="mt-0.5 size-6 shrink-0 text-orange-500" />
              <span>
                Maksa turvaliselt oma internetipangas (Montonio). Pärast kinnitamist hoiame esemeid makse jaoks 30 minutit.
              </span>
            </p>
          </section>
        </div>

        <aside id="order-summary" class="lg:sticky lg:top-24 lg:self-start">
          <div class="rounded-3xl border border-orange-100 bg-white p-5 sm:p-6">
            <h2 class="text-lg font-black text-stone-900">Tellimus</h2>
            <ul id="summary-lines" class="mt-4 space-y-3">
              <li :for={oi <- @cart.order_items} id={"summary-#{oi.item_id}"} class="flex gap-3">
                <div class="size-14 shrink-0 overflow-hidden rounded-xl bg-orange-100/60">
                  <img
                    :if={List.first(oi.item.images)}
                    src={~p"/img/320/#{List.first(oi.item.images).id}"}
                    alt=""
                    class="size-full object-cover"
                  />
                </div>
                <div class="min-w-0 flex-1">
                  <p class="text-sm font-bold leading-snug text-stone-800">{oi.title}</p>
                  <p class="mt-0.5 text-sm font-black text-stone-900">
                    {Labels.cents(oi.price_cents)}
                  </p>
                </div>
              </li>
            </ul>

            <dl class="mt-5 space-y-2 border-t border-orange-100 pt-4 text-sm">
              <div class="flex justify-between">
                <dt class="text-stone-500">Tooted ({length(@cart.order_items)})</dt>
                <dd id="summary-items" class="font-semibold">
                  {Labels.cents(@cart.items_total_cents)}
                </dd>
              </div>
              <div class="flex justify-between">
                <dt class="text-stone-500">Tarne</dt>
                <dd id="summary-shipping" class="font-semibold">
                  <%= cond do %>
                    <% is_nil(@delivery_method) -> %>
                      <span class="text-stone-400">vali kättesaamise viis</span>
                    <% shipping_cents(@delivery_method, @rate_options) == 0 -> %>
                      Tasuta
                    <% true -> %>
                      {Labels.cents(shipping_cents(@delivery_method, @rate_options))}
                  <% end %>
                </dd>
              </div>
              <div class="flex justify-between border-t border-orange-100 pt-3 text-base">
                <dt class="font-black text-stone-900">Kokku</dt>
                <dd id="summary-total" class="font-black text-stone-900">
                  {Labels.cents(total_cents(@cart, @delivery_method, @rate_options))}
                </dd>
              </div>
            </dl>

            <button
              id="checkout-submit"
              type="submit"
              phx-disable-with="Saadan..."
              class={[primary_button(), "mt-6 w-full"]}
            >
              Kinnita tellimus
            </button>
            <p class="mt-3 text-center text-xs text-stone-400">
              Tellimuse kinnitamisega nõustud ostutingimustega.
            </p>
          </div>
        </aside>
      </.form>
    </div>
    """
  end

  defp delivery_error?(form) do
    Phoenix.Component.used_input?(form[:delivery_method]) and form[:delivery_method].errors != []
  end

  attr :id, :string, required: true
  attr :icon, :string, required: true
  attr :title, :string, required: true
  attr :text, :string, required: true
  slot :inner_block

  defp state_card(assigns) do
    ~H"""
    <div id={@id} class="mx-auto max-w-lg py-16 text-center">
      <.icon name={@icon} class="mx-auto size-12 text-orange-400" />
      <h1 class="mt-4 text-3xl font-black text-stone-900">{@title}</h1>
      <p class="mt-2 text-stone-500">{@text}</p>
      <div class="mt-6">{render_slot(@inner_block)}</div>
    </div>
    """
  end

  defp primary_button do
    "inline-flex items-center justify-center gap-2 rounded-full bg-orange-500 px-6 py-3 font-extrabold text-white shadow-lg shadow-orange-500/30 transition hover:-translate-y-0.5 hover:bg-orange-600"
  end

  defp field_class do
    "w-full rounded-xl border-2 border-stone-200 bg-white px-4 py-2.5 text-stone-900 outline-none transition focus:border-orange-500"
  end

  defp field_error_class, do: "border-red-400! focus:border-red-500!"
end
