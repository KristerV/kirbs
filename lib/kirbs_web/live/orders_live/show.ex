defmodule KirbsWeb.OrdersLive.Show do
  @moduledoc """
  Admin: process one order start to finish. Shows the next step, the items to pick (photo, bag
  number, client) with a saved packing checklist, where to send the parcel, the Montonio shipment
  and label, payment facts and the OrderEvent timeline.
  """
  use KirbsWeb, :live_view

  alias Kirbs.Notifications.Categories
  alias Kirbs.Resources.{Notification, Order, OrderEvent, OrderItem}

  alias Kirbs.Services.Orders.{
    CreateMontonioShipment,
    FetchMontonioLabel,
    MarkItemLost,
    RefundOrder
  }

  alias Kirbs.Shipping.Rates
  alias KirbsWeb.Shop.Labels

  @load [order_items: [item: [:images, bag: :client]]]

  # Permanent SmartPosti code for the shop's Montonio contract, valid for every shipment.
  @smartposti_merchant_code "9435896"

  def mount(%{"id" => id}, _session, socket) do
    case fetch_order(id) do
      {:ok, %Order{} = order} ->
        {:ok,
         socket
         |> assign(:page_title, "Order #{order.reference}")
         |> assign_order(order)
         |> assign(:note_form, note_form())
         |> assign(:refund_form, refund_form())
         |> assign(:refund_open?, false)
         |> assign(:ship_form, ship_form())
         |> assign_events()}

      _ ->
        {:ok, socket |> put_flash(:error, "Order not found") |> push_navigate(to: ~p"/orders")}
    end
  end

  def handle_event("toggle_packed", %{"id" => order_item_id}, socket) do
    case Enum.find(socket.assigns.order.order_items, &(&1.id == order_item_id)) do
      nil ->
        {:noreply, socket}

      order_item ->
        result =
          if order_item.packed_at,
            do: OrderItem.unmark_packed(order_item),
            else: OrderItem.mark_packed(order_item)

        {:noreply, after_action(socket, result, nil)}
    end
  end

  def handle_event("mark_paid", _params, socket) do
    result = Order.mark_paid(socket.assigns.order, %{}, context: %{event_source: :admin})
    {:noreply, after_action(socket, result, "Marked as paid")}
  end

  def handle_event("cancel", _params, socket) do
    result =
      Order.cancel(socket.assigns.order, %{cancel_reason: "admin"},
        context: %{event_source: :admin}
      )

    {:noreply, after_action(socket, result, "Cancelled")}
  end

  def handle_event("open_refund", _params, socket),
    do: {:noreply, assign(socket, refund_open?: true, refund_form: refund_form())}

  def handle_event("close_refund", _params, socket),
    do: {:noreply, assign(socket, :refund_open?, false)}

  def handle_event("refund", %{"refund" => %{"message" => message} = params}, socket) do
    by_hand? = params["by_hand"] == "true" or is_nil(socket.assigns.order.montonio_order_uuid)
    email_buyer? = params["email_buyer"] != "false"

    result =
      RefundOrder.run(socket.assigns.order.id, message,
        by_hand: by_hand?,
        email_buyer: email_buyer?
      )

    success =
      Enum.join(
        [
          if(by_hand?, do: "Marked refunded by hand", else: "Refund requested from Montonio"),
          if(email_buyer?, do: "the buyer was emailed", else: "no email sent")
        ],
        ", "
      )

    socket = if match?({:ok, _}, result), do: assign(socket, :refund_open?, false), else: socket
    {:noreply, after_action(socket, result, success)}
  end

  def handle_event("mark_lost", %{"id" => order_item_id}, socket) do
    result = MarkItemLost.run(socket.assigns.order.id, order_item_id)
    {:noreply, after_action(socket, result, "Marked lost: no longer a sale, not paid out")}
  end

  def handle_event("create_shipment", _params, socket) do
    result = CreateMontonioShipment.run(socket.assigns.order.id)
    {:noreply, after_action(socket, result, "Shipment created")}
  end

  def handle_event("fetch_label", _params, socket) do
    result = FetchMontonioLabel.run(socket.assigns.order.id)
    {:noreply, after_action(socket, result, "Label ready")}
  end

  def handle_event("mark_shipped", %{"ship" => %{"tracking_number" => tracking}}, socket) do
    tracking = if String.trim(tracking) == "", do: nil, else: String.trim(tracking)

    result =
      Order.mark_shipped(socket.assigns.order, %{tracking_number: tracking},
        context: %{event_source: :admin}
      )

    {:noreply,
     socket |> assign(:ship_form, ship_form()) |> after_action(result, "Marked as shipped")}
  end

  def handle_event("deliver_in_person", _params, socket) do
    result = Order.deliver_in_person(socket.assigns.order, context: %{event_source: :admin})
    {:noreply, after_action(socket, result, "Delivered in person")}
  end

  def handle_event("add_note", %{"note" => %{"summary" => summary}}, socket) do
    summary = String.trim(summary)

    if summary == "" do
      {:noreply, socket}
    else
      case OrderEvent.add_note(%{order_id: socket.assigns.order.id, summary: summary}) do
        {:ok, _event} ->
          {:noreply, socket |> assign(:note_form, note_form()) |> assign_events()}

        {:error, error} ->
          {:noreply, put_flash(socket, :error, "Failed: " <> error_text(error))}
      end
    end
  end

  # Reloads the order and timeline after any action (shipment calls store their error on the
  # order too, so reload on failure as well).
  defp after_action(socket, result, success) do
    {:ok, order} = fetch_order(socket.assigns.order.id)
    socket = socket |> assign_order(order) |> assign_events()

    case result do
      {:ok, _} when is_binary(success) -> put_flash(socket, :info, success)
      {:ok, _} -> socket
      {:error, error} -> put_flash(socket, :error, "Failed: " <> error_text(error))
    end
  end

  defp fetch_order(id), do: Order.get(id, load: @load, not_found_error?: false)

  # Items sorted by bag number, so picking walks the bags in order.
  defp assign_order(socket, order) do
    items = Enum.sort_by(order.order_items, &bag_number(&1.item))
    order = %{order | order_items: items}

    socket
    |> assign(:order, order)
    |> assign(:packed_count, Enum.count(items, & &1.packed_at))
    |> assign(:next_step, next_step(order))
  end

  defp note_form, do: to_form(%{"summary" => ""}, as: :note)
  defp ship_form, do: to_form(%{"tracking_number" => ""}, as: :ship)

  defp refund_form,
    do:
      to_form(
        %{
          "message" => "Kahjuks selgus, et tellitud toode ei ole enam saadaval.",
          "by_hand" => "false",
          "email_buyer" => "true"
        },
        as: :refund
      )

  defp refundable?(order),
    do: order.status == :paid or order.payment_status == :refund_failed

  defp assign_events(socket) do
    order_id = socket.assigns.order.id

    socket
    |> assign(:events, OrderEvent.list_for_order!(order_id))
    |> assign(:notifications, Notification.list_for_order!(order_id))
  end

  defp notification_badge(:sent), do: "badge-success"
  defp notification_badge(:failed), do: "badge-error"
  defp notification_badge(:blocked), do: "badge-warning"
  defp notification_badge(_status), do: "badge-ghost"

  defp error_text(%{__exception__: true} = error), do: Exception.message(error)
  defp error_text(:no_shipment), do: "no Montonio shipment yet"
  defp error_text(text) when is_binary(text), do: text
  defp error_text(error), do: inspect(error)

  defp bag_number(%{bag: %{number: number}}), do: number
  defp bag_number(_item), do: nil

  defp deliver_in_person_confirm(%{montonio_shipment_id: nil} = order),
    do: "Mark #{order.reference} as delivered in person? No email is sent."

  defp deliver_in_person_confirm(order),
    do:
      "Mark #{order.reference} as delivered in person? No email is sent. Montonio shipment #{order.montonio_shipment_id} stays unused: cancel it in the Montonio partner system if needed."

  defp all_packed?(order), do: Enum.all?(order.order_items, & &1.packed_at)

  defp montonio?(order), do: order.payment_method == :montonio

  # {step key, headline, hint} — the one thing to do next on this order.
  defp next_step(%{status: :pending}),
    do: {:cart, "Cart still open", "The buyer hasn't checked out yet. Nothing to do."}

  defp next_step(%{status: :reserved} = order),
    do:
      {:payment, "Waiting for payment",
       "Items are held until #{format_time(order.reserved_until)}. Mark paid if the money arrived outside Montonio."}

  defp next_step(%{status: :paid} = order) do
    cond do
      not all_packed?(order) ->
        {:pack, "Pack the items",
         "Find each item in its bag (sorted by bag number below) and tick it off as it goes in the parcel."}

      not montonio?(order) ->
        {:ship, "Ship the parcel",
         "Not a Montonio order: create the label by hand, then mark it shipped."}

      is_nil(order.montonio_shipment_id) ->
        {:shipment, "Create the Montonio shipment",
         "Everything is packed. Create the shipment to get a label."}

      is_nil(order.shipment_label_url) ->
        {:label, "Prepare the label", "The shipment exists. Prepare the label PDF."}

      true ->
        {:drop_off, "Print the label and drop the parcel off", drop_off_hint(order)}
    end
  end

  defp next_step(%{status: :shipped}),
    do: {:transit, "In transit", "Waiting for the buyer to pick it up."}

  defp next_step(%{status: :delivered, fulfillment: :in_person}),
    do: {:done, "Done", "Delivered to the buyer in person."}

  defp next_step(%{status: :delivered}), do: {:done, "Done", "Delivered to the buyer."}

  # Refunded before kirbs could call Montonio (or by hand in the partner system).
  defp next_step(%{status: :cancelled, payment_status: :refunded, montonio_refund_uuid: nil} = o)
       when is_binary(o.montonio_order_uuid),
       do:
         {:cancelled, "Cancelled, refunded by hand",
          "Refunded outside Montonio (e.g. bank transfer), so don't refund it in Montonio too. The items stay sold: relist them by hand, or mark a lost one Lost under Items."}

  defp next_step(%{status: :cancelled, payment_status: :refunded, montonio_refund_uuid: nil}),
    do:
      {:cancelled, "Cancelled, refund by hand",
       "No Montonio payment to refund: send the money back yourself. The items stay sold: relist them by hand, or mark a lost one Lost under Items."}

  defp next_step(%{status: :cancelled, payment_status: :refunded}),
    do:
      {:cancelled, "Cancelled and refunded",
       "Montonio refunded the buyer. The items stay sold: relist them by hand, or mark a lost one Lost under Items."}

  defp next_step(%{status: :cancelled, payment_status: :refund_pending} = order),
    do:
      {:cancelled, "Cancelled, refund in progress",
       "Montonio is refunding #{money(order.refunded_cents, order.currency)} (#{order.refund_status}). The buyer was emailed. Nothing to do unless it fails."}

  defp next_step(%{status: :cancelled, payment_status: :refund_failed} = order),
    do:
      {:refund, "Refund failed",
       "Montonio did not refund the buyer (#{order.refund_status}#{if order.refund_failure_reason, do: ": " <> order.refund_failure_reason}). Try again below or refund by hand in the Montonio partner system."}

  defp next_step(%{status: :cancelled} = order),
    do: {:cancelled, "Cancelled", order.cancel_reason || "The items were released."}

  defp drop_off_hint(%{delivery_method: :smartposti_parcel_machine, drop_off_pin: pin})
       when is_binary(pin) do
    "Stick the label on the parcel. At a SmartPosti machine with a touchscreen (keypad-only machines don't work), choose Send parcel and enter the drop-off code #{pin}. The order moves to shipped when Montonio reports it in transit."
  end

  defp drop_off_hint(%{delivery_method: :smartposti_parcel_machine}) do
    "Stick the label on the parcel. At a SmartPosti machine with a touchscreen (keypad-only machines don't work, in Saue use the one in Rimi), choose Send parcel, scan the label or enter the tracking number, and use the shop's permanent code #{@smartposti_merchant_code}. The order moves to shipped when Montonio reports it in transit."
  end

  defp drop_off_hint(%{drop_off_pin: pin} = order) when is_binary(pin) do
    "Stick the label on the parcel and take it to any #{carrier(order)} parcel machine. Drop-off code: #{pin}. The order moves to shipped when Montonio reports it in transit."
  end

  defp drop_off_hint(order) do
    "Stick the label on the parcel and take it to any #{carrier(order)} parcel machine. The order moves to shipped when Montonio reports it in transit."
  end

  defp carrier(%{pickup_point_carrier: carrier}) when is_binary(carrier), do: carrier
  defp carrier(%{delivery_method: method}) when not is_nil(method), do: Rates.label(method)
  defp carrier(_order), do: "carrier"

  @progress [
    {:paid, "Paid"},
    {:packed, "Packed"},
    {:label, "Label"},
    {:shipped, "Shipped"},
    {:delivered, "Delivered"}
  ]

  defp progress(%{fulfillment: :in_person} = order) do
    [
      {:paid, "Paid", true},
      {:packed, "Packed", all_packed?(order)},
      {:delivered, "Delivered in person", true}
    ]
  end

  defp progress(order) do
    reached = %{
      paid: order.status in [:paid, :shipped, :delivered],
      packed: order.order_items != [] and all_packed?(order),
      label: not is_nil(order.shipment_label_url) or order.status in [:shipped, :delivered],
      shipped: order.status in [:shipped, :delivered],
      delivered: order.status == :delivered
    }

    Enum.map(@progress, fn {key, label} -> {key, label, reached[key]} end)
  end

  defp step_class(:done), do: "alert-success"
  defp step_class(:cancelled), do: "alert-error"
  defp step_class(:cart), do: ""
  defp step_class(:transit), do: "alert-info"
  defp step_class(_), do: "alert-warning"

  defp badge_class(:pending), do: "badge-ghost"
  defp badge_class(:reserved), do: "badge-warning"
  defp badge_class(:paid), do: "badge-success"
  defp badge_class(:shipped), do: "badge-info"
  defp badge_class(:delivered), do: "badge-success badge-outline"
  defp badge_class(:cancelled), do: "badge-error badge-outline"

  defp format_time(nil), do: "-"

  defp format_time(%DateTime{} = dt) do
    dt |> DateTime.shift_zone!("Europe/Tallinn") |> Calendar.strftime("%d.%m.%Y %H:%M")
  end

  defp money(nil, _currency), do: "-"
  defp money(cents, "EUR"), do: Labels.cents(cents)
  defp money(cents, currency), do: "#{Labels.cents(cents)} #{currency}"

  defp item_details(item) do
    [item.brand, item.size && "size #{item.size}", item.colors && Enum.join(item.colors, ", ")]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" · ")
  end

  defp fact(assigns) do
    ~H"""
    <div class="flex justify-between gap-4 py-1 text-sm border-b border-base-200 last:border-0">
      <dt class="text-base-content/60">{@label}</dt>
      <dd class="font-medium text-right break-all">{render_slot(@inner_block)}</dd>
    </div>
    """
  end

  def render(assigns) do
    assigns = assign(assigns, :progress, progress(assigns.order))

    ~H"""
    <div class="bg-base-300 min-h-screen">
      <div class="max-w-6xl mx-auto p-6 space-y-6">
        <div class="flex flex-wrap items-center justify-between gap-4">
          <div>
            <h1 class="text-3xl font-bold">
              Order <span class="font-mono" id="order-reference">{@order.reference}</span>
              <span id="order-status" class={["badge badge-lg ml-2", badge_class(@order.status)]}>
                {@order.status}
              </span>
              <span
                :if={@order.fulfillment == :in_person}
                id="order-fulfillment"
                class="badge badge-lg badge-ghost ml-1"
              >
                in person
              </span>
            </h1>
            <p class="text-sm text-base-content/60 mt-1">
              created {format_time(@order.created_at)}
              <span :if={@order.paid_at}>· paid {format_time(@order.paid_at)}</span>
            </p>
          </div>
          <.link navigate={~p"/orders"} id="back-to-orders" class="btn btn-outline btn-sm">
            All orders
          </.link>
        </div>

        <ul
          :if={@order.status not in [:pending, :reserved, :cancelled]}
          id="order-progress"
          class="steps w-full"
        >
          <li
            :for={{key, label, reached} <- @progress}
            id={"progress-#{key}"}
            class={["step", reached && "step-success"]}
          >
            {label}
          </li>
        </ul>

        <div
          id="next-step"
          data-step={elem(@next_step, 0)}
          role="alert"
          class={["alert shadow", step_class(elem(@next_step, 0))]}
        >
          <.icon name="hero-arrow-right-circle" class="w-6 h-6 shrink-0" />
          <div>
            <h2 class="font-bold">{elem(@next_step, 1)}</h2>
            <p class="text-sm">{elem(@next_step, 2)}</p>
          </div>
        </div>

        <div class="grid gap-6 lg:grid-cols-3">
          <div class="lg:col-span-2 space-y-6">
            <div id="order-items" class="card bg-base-100 shadow-xl">
              <div class="card-body">
                <div class="flex items-center justify-between">
                  <h2 class="card-title">Items</h2>
                  <span id="packed-count" class="text-sm text-base-content/60">
                    {@packed_count}/{length(@order.order_items)} packed
                  </span>
                </div>

                <ul class="divide-y divide-base-200">
                  <li
                    :for={oi <- @order.order_items}
                    id={"order-item-#{oi.id}"}
                    data-packed={to_string(not is_nil(oi.packed_at))}
                    class={[
                      "flex gap-4 py-3 items-center transition-opacity",
                      oi.packed_at && "opacity-60"
                    ]}
                  >
                    <input
                      :if={@order.status in [:paid, :shipped, :delivered]}
                      type="checkbox"
                      id={"pack-#{oi.id}"}
                      phx-click="toggle_packed"
                      phx-value-id={oi.id}
                      checked={not is_nil(oi.packed_at)}
                      class="checkbox checkbox-success checkbox-lg"
                      aria-label={"Packed #{oi.title}"}
                    />
                    <.link navigate={~p"/items/#{oi.item_id}"} class="shrink-0">
                      <img
                        :if={oi.item.images != []}
                        src={~p"/img/320/#{List.first(oi.item.images).id}"}
                        alt={oi.title}
                        class="w-24 h-24 object-cover rounded-lg hover:scale-105 transition-transform"
                      />
                      <div
                        :if={oi.item.images == []}
                        class="w-24 h-24 rounded-lg bg-base-200 flex items-center justify-center"
                      >
                        <.icon name="hero-photo" class="w-8 h-8 text-base-content/30" />
                      </div>
                    </.link>
                    <div class="grow min-w-0">
                      <.link
                        navigate={~p"/items/#{oi.item_id}"}
                        class="font-bold link link-hover block truncate"
                      >
                        {oi.title}
                      </.link>
                      <p class="text-sm text-base-content/70">{item_details(oi.item)}</p>
                      <p :if={oi.packed_at} class="text-xs text-success mt-1">
                        packed {format_time(oi.packed_at)}
                      </p>
                    </div>
                    <div class="text-right shrink-0">
                      <.link
                        :if={oi.item.bag}
                        navigate={~p"/bags/#{oi.item.bag.id}"}
                        id={"bag-#{oi.id}"}
                        class="badge badge-lg badge-neutral font-mono hover:badge-primary"
                      >
                        bag #{oi.item.bag.number}
                      </.link>
                      <p :if={oi.item.bag && oi.item.bag.client} class="text-xs mt-1">
                        {oi.item.bag.client.name}
                      </p>
                      <p class="font-bold mt-1">{Labels.cents(oi.price_cents)}</p>
                      <span
                        :if={oi.item.status == :lost}
                        id={"lost-#{oi.id}"}
                        class="badge badge-warning badge-sm mt-1"
                      >
                        lost
                      </span>
                      <button
                        :if={@order.status == :cancelled and oi.item.status == :sold}
                        id={"mark-lost-#{oi.id}"}
                        phx-click="mark_lost"
                        phx-value-id={oi.id}
                        data-confirm={"Mark #{oi.title} as lost? It stops counting as a sale and the client is not paid for it."}
                        class="btn btn-ghost btn-xs text-warning mt-1"
                      >
                        Lost
                      </button>
                    </div>
                  </li>
                </ul>

                <dl class="mt-2">
                  <.fact label="Items">{money(@order.items_total_cents, @order.currency)}</.fact>
                  <.fact label="Shipping">{money(@order.shipping_cents, @order.currency)}</.fact>
                  <.fact label="Total">{money(@order.total_cents, @order.currency)}</.fact>
                </dl>
              </div>
            </div>

            <div id="order-shipment" class="card bg-base-100 shadow-xl">
              <div class="card-body">
                <h2 class="card-title">Shipping</h2>

                <div class="grid gap-4 sm:grid-cols-2">
                  <div id="order-buyer">
                    <p class="text-xs uppercase text-base-content/60">Send to</p>
                    <p class="font-bold">{@order.buyer_name || "-"}</p>
                    <p class="text-sm">{@order.buyer_phone}</p>
                    <p class="text-sm">{@order.buyer_email}</p>
                  </div>
                  <div id="order-delivery">
                    <p class="text-xs uppercase text-base-content/60">Destination</p>
                    <p class="font-bold">{@order.pickup_point_name || "-"}</p>
                    <p class="text-sm text-base-content/70">
                      {if @order.delivery_method, do: Rates.label(@order.delivery_method)}
                    </p>
                    <p :if={@order.pickup_point_id} class="text-xs text-base-content/60">
                      {@order.pickup_point_carrier} · {@order.pickup_point_id}
                    </p>
                  </div>
                </div>

                <div
                  :if={montonio?(@order) and @order.status in [:paid, :shipped, :delivered]}
                  class="mt-3 rounded-lg bg-base-200 p-4 text-sm"
                >
                  <p class="text-xs uppercase text-base-content/60">Montonio shipment</p>
                  <p :if={@order.montonio_shipment_id}>
                    Status:
                    <span id="shipment-status" class="font-bold">
                      {@order.shipment_status || "-"}
                    </span>
                    <span :if={@order.tracking_number}>
                      · tracking
                      <a
                        :if={@order.tracking_url}
                        href={@order.tracking_url}
                        target="_blank"
                        rel="noopener"
                        class="link"
                      >
                        {@order.tracking_number}
                      </a>
                      <span :if={!@order.tracking_url}>{@order.tracking_number}</span>
                    </span>
                  </p>
                  <p :if={@order.drop_off_pin} id="drop-off-pin" class="mt-1">
                    Drop-off code:
                    <span class="font-mono text-lg font-bold tracking-widest">
                      {@order.drop_off_pin}
                    </span>
                  </p>
                  <p :if={is_nil(@order.montonio_shipment_id)} class="text-base-content/70">
                    Not created yet.
                  </p>
                  <p :if={@order.shipment_error} id="shipment-error" class="text-error">
                    {@order.shipment_error}
                  </p>

                  <div :if={@order.status == :paid} class="mt-3 flex flex-wrap gap-2">
                    <button
                      :if={is_nil(@order.montonio_shipment_id)}
                      id="create-shipment"
                      phx-click="create_shipment"
                      phx-disable-with="Creating…"
                      class={[
                        "btn btn-sm",
                        if(all_packed?(@order), do: "btn-warning", else: "btn-ghost")
                      ]}
                    >
                      {if @order.shipment_error, do: "Retry shipment", else: "Create shipment"}
                    </button>
                    <button
                      :if={@order.montonio_shipment_id}
                      id="fetch-label"
                      phx-click="fetch_label"
                      phx-disable-with="Preparing…"
                      class="btn btn-outline btn-sm"
                    >
                      {if @order.shipment_label_url, do: "Refresh label", else: "Prepare label"}
                    </button>
                    <a
                      :if={@order.shipment_label_url}
                      id="download-label"
                      href={@order.shipment_label_url}
                      target="_blank"
                      rel="noopener"
                      class="btn btn-primary btn-sm"
                    >
                      <.icon name="hero-printer" class="w-4 h-4" /> Open label
                    </a>
                  </div>
                </div>

                <div
                  :if={@order.status == :paid}
                  id="manual-fulfillment"
                  class="mt-3 flex flex-wrap items-end justify-between gap-3 border-t border-base-200 pt-3"
                >
                  <.form
                    for={@ship_form}
                    id="mark-shipped-form"
                    phx-submit="mark_shipped"
                    class="flex items-end gap-2"
                  >
                    <.input
                      field={@ship_form[:tracking_number]}
                      type="text"
                      placeholder="Tracking number (optional)"
                      class="input input-bordered input-sm w-56"
                    />
                    <button
                      id="mark-shipped"
                      type="submit"
                      phx-disable-with="Saving…"
                      data-confirm={"Mark #{@order.reference} shipped? The buyer gets an \"on the way\" email."}
                      class="btn btn-outline btn-sm mb-2"
                    >
                      <.icon name="hero-truck" class="w-4 h-4" /> Mark shipped
                    </button>
                  </.form>
                  <button
                    id="deliver-in-person"
                    phx-click="deliver_in_person"
                    phx-disable-with="Saving…"
                    data-confirm={deliver_in_person_confirm(@order)}
                    class="btn btn-outline btn-sm mb-2"
                  >
                    <.icon name="hero-hand-raised" class="w-4 h-4" /> Delivered in person
                  </button>
                </div>
              </div>
            </div>

            <div id="order-timeline" class="card bg-base-100 shadow-xl">
              <div class="card-body">
                <h2 class="card-title">Timeline</h2>
                <ol class="space-y-3">
                  <li :if={@events == []} id="timeline-empty" class="text-base-content/60">
                    No events yet
                  </li>
                  <li
                    :for={event <- @events}
                    id={"event-#{event.id}"}
                    data-kind={event.kind}
                    class="border-l-4 border-base-300 pl-3"
                  >
                    <div class="text-xs text-base-content/60">
                      {format_time(event.occurred_at)}
                      <span class="badge badge-sm badge-ghost ml-1">{event.kind}</span>
                      <span class="badge badge-sm badge-outline">{event.source}</span>
                    </div>
                    <div class="text-sm">{event.summary}</div>
                    <details :if={map_size(event.payload) > 0} class="text-xs">
                      <summary class="cursor-pointer text-base-content/60">payload</summary>
                      <pre class="overflow-x-auto bg-base-200 p-2 rounded">{Jason.encode!(event.payload, pretty: true)}</pre>
                    </details>
                  </li>
                </ol>

                <.form
                  for={@note_form}
                  id="note-form"
                  phx-submit="add_note"
                  class="flex gap-2 mt-4"
                >
                  <div class="grow">
                    <.input field={@note_form[:summary]} type="text" placeholder="Add a note" />
                  </div>
                  <button id="add-note" type="submit" class="btn btn-primary">Add note</button>
                </.form>
              </div>
            </div>

            <div id="order-notifications" class="card bg-base-100 shadow-xl">
              <div class="card-body">
                <h2 class="card-title">
                  Emails
                  <.link
                    navigate={~p"/notifications"}
                    class="text-xs font-normal link link-hover ml-auto"
                  >
                    all notifications →
                  </.link>
                </h2>
                <p :if={@notifications == []} class="text-base-content/60">No emails yet</p>
                <ul class="space-y-2">
                  <li
                    :for={n <- @notifications}
                    id={"notification-#{n.id}"}
                    class="flex items-start justify-between gap-3 text-sm"
                  >
                    <div>
                      <div>{Categories.label(n.category)}</div>
                      <div class="text-xs text-base-content/60">
                        {n.recipient} · {format_time(n.sent_at || n.created_at)}
                      </div>
                      <div :if={n.blocked_reason || n.error} class="text-xs text-error">
                        {n.blocked_reason || n.error}
                      </div>
                    </div>
                    <span class={["badge badge-sm", notification_badge(n.status)]}>{n.status}</span>
                  </li>
                </ul>
              </div>
            </div>
          </div>

          <div class="space-y-6">
            <div
              :if={@order.status in [:reserved, :cancelled, :paid, :pending]}
              id="order-actions"
              class="card bg-base-100 shadow-xl"
            >
              <div class="card-body gap-2">
                <h2 class="card-title">Actions</h2>
                <button
                  :if={
                    @order.status in [:reserved, :cancelled] and
                      @order.payment_status in [:unpaid, :failed]
                  }
                  id="mark-paid"
                  phx-click="mark_paid"
                  data-confirm={"Mark #{@order.reference} as paid? The items will be marked sold."}
                  class="btn btn-success btn-sm"
                >
                  Mark paid
                </button>
                <button
                  :if={@order.status in [:pending, :reserved]}
                  id="cancel"
                  phx-click="cancel"
                  data-confirm={"Cancel #{@order.reference} and release the items?"}
                  class="btn btn-ghost btn-sm"
                >
                  Cancel
                </button>
                <button
                  :if={refundable?(@order)}
                  id="open-refund"
                  type="button"
                  phx-click="open_refund"
                  class="btn btn-ghost btn-sm text-error"
                >
                  {if @order.payment_status == :refund_failed,
                    do: "Retry refund",
                    else: "Cancel and refund"}
                </button>
              </div>
            </div>

            <div id="order-payment" class="card bg-base-100 shadow-xl">
              <dl class="card-body">
                <h2 class="card-title">Payment</h2>
                <.fact label="Method">{@order.payment_method}</.fact>
                <.fact label="Status">{@order.payment_status}</.fact>
                <.fact label="Paid at">{format_time(@order.paid_at)}</.fact>
                <.fact label="Amount paid">
                  {money(@order.amount_paid_cents, @order.currency)}
                </.fact>
                <.fact :if={@order.refund_status} label="Montonio refund">
                  <span id="refund-status">{@order.refund_status}</span>
                  {if @order.refund_failure_reason, do: "· #{@order.refund_failure_reason}"}
                </.fact>
                <.fact :if={@order.refunded_cents} label="Refunded">
                  {money(@order.refunded_cents, @order.currency)} · {format_time(@order.refunded_at)}
                </.fact>
                <.fact :if={@order.payment_failure_reason} label="Failure reason">
                  {@order.payment_failure_reason}
                </.fact>
                <.fact :if={@order.cancel_reason} label="Cancel reason">
                  {@order.cancel_reason}
                </.fact>
                <details class="text-sm mt-2">
                  <summary class="cursor-pointer text-base-content/60">Montonio details</summary>
                  <.fact label="Order uuid">{@order.montonio_order_uuid || "-"}</.fact>
                  <.fact label="Order ref">{@order.montonio_order_ref || "-"}</.fact>
                  <.fact label="Payment method">{@order.montonio_payment_method || "-"}</.fact>
                  <.fact label="Last status">{@order.last_montonio_status || "-"}</.fact>
                  <.fact label="Shipment id">{@order.montonio_shipment_id || "-"}</.fact>
                  <.fact label="Shipped at">{format_time(@order.shipped_at)}</.fact>
                  <.fact label="Delivered at">{format_time(@order.delivered_at)}</.fact>
                </details>
              </dl>
            </div>
          </div>
        </div>
      </div>
      <div
        :if={@refund_open? and refundable?(@order)}
        id="refund-modal"
        class="modal modal-open"
        role="dialog"
        aria-labelledby="refund-modal-title"
        phx-window-keydown="close_refund"
        phx-key="escape"
      >
        <div class="modal-box max-w-lg">
          <h3 id="refund-modal-title" class="text-lg font-bold">
            Cancel and refund {@order.reference}
          </h3>
          <p class="mt-1 text-sm text-base-content/70">
            {money(@order.amount_paid_cents || @order.total_cents, @order.currency)} · {@order.buyer_name} · the items stay sold
          </p>
          <.form for={@refund_form} id="refund-form" phx-submit="refund" class="mt-5 space-y-4">
            <div :if={@order.montonio_order_uuid} class="space-y-2">
              <div class="text-sm font-semibold">How does the money go back?</div>
              <label class="flex cursor-pointer items-start gap-3 rounded-lg border border-base-300 p-3 transition has-checked:border-error has-checked:bg-error/5">
                <input
                  type="radio"
                  name={@refund_form[:by_hand].name}
                  value="false"
                  checked={@refund_form[:by_hand].value != "true"}
                  class="radio radio-sm radio-error mt-0.5"
                />
                <span class="text-sm">
                  <span class="font-medium">Refund through Montonio</span>
                  <span class="block text-base-content/60">
                    Montonio sends the money back to the buyer's account.
                  </span>
                </span>
              </label>
              <label class="flex cursor-pointer items-start gap-3 rounded-lg border border-base-300 p-3 transition has-checked:border-error has-checked:bg-error/5">
                <input
                  type="radio"
                  name={@refund_form[:by_hand].name}
                  value="true"
                  checked={@refund_form[:by_hand].value == "true"}
                  class="radio radio-sm radio-error mt-0.5"
                />
                <span class="text-sm">
                  <span class="font-medium">Already refunded by hand</span>
                  <span class="block text-base-content/60">
                    Bank transfer etc. Only marks it refunded, Montonio is not touched.
                  </span>
                </span>
              </label>
            </div>
            <p :if={is_nil(@order.montonio_order_uuid)} class="text-sm text-base-content/70">
              No Montonio payment: send the money back by hand.
            </p>

            <.input
              field={@refund_form[:message]}
              type="textarea"
              rows="3"
              label="Reason (kept as the cancel reason)"
            />
            <.input
              field={@refund_form[:email_buyer]}
              type="checkbox"
              label="Email the buyer this reason"
            />

            <div class="modal-action">
              <button
                id="close-refund"
                type="button"
                phx-click="close_refund"
                class="btn btn-ghost btn-sm"
              >
                Back
              </button>
              <button
                id="refund"
                type="submit"
                phx-disable-with="Saving..."
                class="btn btn-error btn-sm"
              >
                Cancel and refund
              </button>
            </div>
          </.form>
        </div>
        <div class="modal-backdrop" phx-click="close_refund"></div>
      </div>
    </div>
    """
  end
end
