defmodule KirbsWeb.ShopLive.Order do
  @moduledoc """
  Order confirmation / status page `/order/:token`. The unguessable token is the only
  credential, so the page is `noindex` and shows what the buyer already knows.

  Sends the Meta pixel `Purchase` once the order shows as paid (on arrival or when the poll
  catches Montonio's webhook), deduplicated per browser by the order id.
  """
  use KirbsWeb, :live_view

  alias Kirbs.Resources.Order
  alias Kirbs.Shipping.Rates
  alias KirbsWeb.Shop.Labels
  alias KirbsWeb.Track

  # Past this, an old order reopened from an email is not a fresh conversion.
  @purchase_window_seconds 7 * 24 * 3600

  def mount(%{"token" => token}, _session, socket) do
    case Order.get_by_token(token, not_found_error?: false) do
      {:ok, %Order{} = order} ->
        {:ok,
         socket
         |> assign(:order, order)
         |> assign(:page_title, "Tellimus #{order.reference} | Kirbs")
         |> assign(:meta, %{robots: "noindex,nofollow"})
         |> assign(:purchase_tracked?, false)
         |> track_purchase()
         |> poll()}

      _ ->
        {:ok, socket |> put_flash(:error, "Tellimust ei leitud") |> push_navigate(to: ~p"/")}
    end
  end

  # Montonio confirms via webhook, possibly after the buyer is back: poll until it settles.
  def handle_info(:refresh, socket) do
    case Order.get_by_token(socket.assigns.order.token, not_found_error?: false) do
      {:ok, %Order{} = order} ->
        {:noreply, socket |> assign(:order, order) |> track_purchase() |> poll()}

      _ ->
        {:noreply, socket}
    end
  end

  defp track_purchase(%{assigns: %{purchase_tracked?: true}} = socket), do: socket

  defp track_purchase(socket) do
    order = socket.assigns.order

    if connected?(socket) and recently_paid?(order) do
      socket
      |> Track.pixel(:paid, %{
        event_id: order.id,
        value: (order.amount_paid_cents || order.total_cents) / 100,
        currency: "EUR",
        content_ids: Enum.map(order.order_items, & &1.item_id)
      })
      |> assign(:purchase_tracked?, true)
    else
      socket
    end
  end

  defp recently_paid?(%Order{status: status, paid_at: %DateTime{} = paid_at})
       when status in [:paid, :shipped, :delivered],
       do: DateTime.diff(DateTime.utc_now(), paid_at) < @purchase_window_seconds

  defp recently_paid?(_), do: false

  defp poll(socket) do
    order = socket.assigns.order

    if connected?(socket) and order.status == :reserved and order.payment_method == :montonio,
      do: Process.send_after(self(), :refresh, 3_000)

    socket
  end

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} meta_pixel_id={@meta_pixel_id} cart={@cart}>
      <div id="order-page" class="mx-auto max-w-2xl">
        <div class="text-center">
          <.icon name={status_icon(@order.status)} class="mx-auto size-12 text-orange-500" />
          <h1
            id="order-status"
            data-status={@order.status}
            class="mt-3 font-[ui-rounded,'Nunito',system-ui,sans-serif] text-3xl font-black tracking-tight text-stone-900 sm:text-4xl"
          >
            {status_title(@order.status)}
          </h1>
          <p class="mt-2 text-stone-500">
            Tellimus
            <span id="order-reference" class="font-bold text-stone-800">{@order.reference}</span>
          </p>
        </div>

        <section
          :if={@order.status == :reserved and @order.payment_method == :montonio}
          id="montonio-awaiting"
          class="mt-8 rounded-3xl border-2 border-orange-300 bg-orange-50 p-6 text-center"
        >
          <p class="text-stone-700">Ootame panga kinnitust. Leht uueneb ise.</p>
          <a
            :if={@order.montonio_payment_url}
            href={@order.montonio_payment_url}
            id="continue-payment"
            class="mt-4 inline-block rounded-full bg-orange-500 px-6 py-2.5 font-bold text-white transition hover:bg-orange-600"
          >
            Jätka maksmisega
          </a>
        </section>

        <section
          :if={@order.status == :pending}
          id="order-pending"
          class="mt-8 rounded-3xl bg-white p-6 text-center ring-1 ring-orange-100"
        >
          <p class="text-stone-600">Tellimus on pooleli.</p>
          <.link
            navigate={~p"/ostukorv"}
            id="resume-checkout"
            class="mt-4 inline-block rounded-full bg-orange-500 px-6 py-2.5 font-bold text-white transition hover:bg-orange-600"
          >
            Jätka vormistamist
          </.link>
        </section>

        <section
          :if={@order.status in [:shipped, :delivered] and @order.tracking_number}
          id="tracking"
          class="mt-8 rounded-3xl bg-white p-6 ring-1 ring-orange-100"
        >
          <p class="text-sm text-stone-500">Jälgimisnumber</p>
          <p class="text-lg font-black text-stone-900">{@order.tracking_number}</p>
          <a
            :if={@order.tracking_url}
            href={@order.tracking_url}
            target="_blank"
            rel="noopener"
            class="mt-1 inline-block text-sm font-semibold text-orange-600 underline underline-offset-2"
          >
            Jälgi saadetist
          </a>
        </section>

        <section class="mt-8 rounded-3xl border border-orange-100 bg-white p-6">
          <h2 class="text-lg font-black text-stone-900">Tellitud</h2>
          <ul id="order-items" class="mt-4 divide-y divide-orange-100">
            <li :for={oi <- @order.order_items} class="flex items-center gap-4 py-3">
              <div class="size-16 shrink-0 overflow-hidden rounded-xl bg-orange-100/60">
                <img
                  :if={List.first(oi.item.images)}
                  src={~p"/img/320/#{List.first(oi.item.images).id}"}
                  alt=""
                  class="size-full object-cover"
                />
              </div>
              <span class="flex-1 font-semibold text-stone-800">{oi.title}</span>
              <span class="font-black text-stone-900">{Labels.cents(oi.price_cents)}</span>
            </li>
          </ul>
          <dl class="mt-4 space-y-2 border-t border-orange-100 pt-4 text-sm">
            <div class="flex justify-between">
              <dt class="text-stone-500">Tarne</dt>
              <dd class="font-semibold">
                {if @order.shipping_cents == 0,
                  do: "Tasuta",
                  else: Labels.cents(@order.shipping_cents)}
              </dd>
            </div>
            <div class="flex justify-between text-base">
              <dt class="font-black text-stone-900">Kokku</dt>
              <dd id="order-total" class="font-black text-stone-900">
                {Labels.cents(@order.total_cents)}
              </dd>
            </div>
          </dl>
          <p :if={@order.delivery_method} id="order-delivery" class="mt-4 text-sm text-stone-600">
            <.icon name="hero-truck" class="size-4" />
            {delivery_text(@order)}
          </p>
        </section>

        <p class="mt-8 text-center">
          <.link navigate={~p"/"} class="font-semibold text-orange-600 hover:underline">
            Tagasi poodi
          </.link>
        </p>
      </div>
    </Layouts.app>
    """
  end

  attr :label, :string, required: true
  attr :id, :string, required: true
  attr :value, :string, required: true

  defp row(assigns) do
    ~H"""
    <div class="flex justify-between gap-4">
      <dt class="text-stone-500">{@label}</dt>
      <dd id={@id} class="select-all text-right font-bold text-stone-900">{@value}</dd>
    </div>
    """
  end

  defp delivery_text(order),
    do: "#{Rates.label(order.delivery_method)}: #{order.pickup_point_name}"

  defp status_icon(:pending), do: "hero-clock"
  defp status_icon(:reserved), do: "hero-banknotes"
  defp status_icon(:paid), do: "hero-check-circle"
  defp status_icon(:shipped), do: "hero-truck"
  defp status_icon(:delivered), do: "hero-gift"
  defp status_icon(:cancelled), do: "hero-x-circle"

  defp status_title(:pending), do: "Tellimus on pooleli"
  defp status_title(:reserved), do: "Aitäh! Ootame makset"
  defp status_title(:paid), do: "Makse laekus, aitäh!"
  defp status_title(:shipped), do: "Tellimus on teel"
  defp status_title(:delivered), do: "Tellimus on kätte antud"
  defp status_title(:cancelled), do: "Tellimus on tühistatud"
end
