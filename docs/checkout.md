# Checkout and orders (Phase 4)

Flow: item page "Lisa ostukorvi" (`Kirbs.Services.Orders.AddToCart`) -> `/ostukorv` -> `/checkout`
-> submit (`Order.submit`, hold extended to 30 min while the buyer pays) -> Montonio ->
`/order/:token` -> `/orders/shipping` (Montonio shipment + label; the shipment webhook marks it
shipped / delivered).

The cart is the browser's pending order: `KirbsWeb.Plugs.CartKey` puts a random `cart_key` in
the session, `Order.get_cart(cart_key)` finds it, `KirbsWeb.LiveCart` assigns it as `@cart` on
every public page (header badge + countdown) and follows it across tabs via
`Kirbs.Orders.CartUpdates`. Every item is held for 1 hour from its own add
(`Kirbs.Orders.Config.reservation_minutes`, stored in `OrderItem.held_until` = the item's
`reserved_until`); the order's `reserved_until` is the oldest item's deadline, which the header
counts down to. `Kirbs.Services.Orders.PruneCart` drops run-out items (the expiry job, the
page timer and `AddToCart` call it); a cart whose items all ran out expires. `Order.remove_item`
releases one item (`RemoveFromCart` deletes an emptied cart). On submit every item moves to the
order's 30 min payment hold. Opening a page never reserves anything, only the add button does.
Payment is Montonio only and delivery is parcel machine only
(Omniva, DPD, SmartPosti): no bank transfer, no own pickup. Emails (paid / shipped) are Oban jobs (`Kirbs.Jobs.SendOrderEmailJob`) enqueued inside the Order actions.

## Order lifecycle

`pending` (the cart: items reserved, no contact yet) -> `reserved` (submitted, awaiting payment) -> `paid`
-> `shipped` -> `delivered`; `cancelled` from pending/reserved (expiry or admin).

Item side: `Item.kirbs_status` `:available -> :reserved (reserved_until) -> :sold`.
`Item.reserve` is a single atomic UPDATE guarded by `Reservable` (available, or reservation already
expired), so two buyers can never both reserve a qty-1 item. `Item.release_reservation(item, held_until)`
only frees an item still held with that exact deadline (never a newer buyer's hold, never a sold item).
`Kirbs.Jobs.ExpireReservationsJob` (cron, every minute) cancels expired orders and sweeps orphaned
item reservations.

## Order API for payment integrations (Montonio)

All in `Kirbs.Resources.Order` (code_interface):

| Call | Use |
|------|-----|
| `Order.start(item_ids, %{ab_visitor_id:, ab_assignments:})` | reserve + open pending order (checkout does this) |
| `Order.submit(order, %{buyer_name:, buyer_email:, buyer_phone:, delivery_method:, pickup_point_id:})` | contact + delivery; status -> `:reserved`; hold = `Orders.Config.hold_deadline(:montonio)` (30 min). Computes `shipping_cents`, `total_cents` (`order.total_cents` is what to charge, EUR cents) |
| `Order.set_montonio_ref(order, %{montonio_order_ref:, montonio_payment_url:})` | store Montonio's order uuid / paymentUrl (unique); records `payment_created` |
| `Order.get_by_token(token)` / `Order.get(id)` | load (with `order_items: [item: :images]`) |
| `Order.mark_paid(order)` | webhook on `paymentStatus == PAID`: sells items, sends paid email, fires funnel `paid`. Errors if already paid or an item was sold elsewhere (check `order.payment_status == :paid` first for idempotency). Allowed from `:reserved` and `:cancelled` (late payment) |
| `Order.cancel(order, %{cancel_reason: "..."})` | unpaid failure/abandon; releases the items |

`order.payment_method` is always `:montonio`. For a Montonio return LiveView that lands the buyer back in the app, fire the
pixel with `KirbsWeb.Track.event(socket, :paid, %{order_id:, value:, currency: "EUR"})`; the
server-side ab_funnel `paid` event is already fired by `mark_paid` from the visitor stored on the order.
The mailer adapter in production is not configured yet (see `config/runtime.exs`).

## Montonio payment path

Without Montonio keys checkout reserves nothing and shows "Makseviis ei ole hetkel saadaval". Submit -> `Services.Orders.StartMontonioPayment` -> external redirect; the webhook/return feed
`Kirbs.Montonio.OrderPaymentHandler` (`mark_paid` / `cancel`), the buyer lands on `/order/:token`
(polls while `reserved`). After `mark_paid`, parcel orders get a Montonio shipment via an Oban job; see
docs/montonio.md for the full flow, owner checklist and sandbox test plan. Admin `/orders` has
"Cancel / refund" for paid orders (bookkeeping only; refund money in Montonio partner system).

## Audit trail

Every Order state change and verified Montonio notification is appended to `order_events`
(`Kirbs.Resources.OrderEvent`) in the same transaction as the change; webhook replays are detected via the
unique (kind, external_id) and change nothing. Payment facts (`paid_at`, `amount_paid_cents`, `currency`,
`montonio_order_uuid`, `montonio_payment_method`, `refunded_*`, `payment_failure_reason`,
`last_montonio_status`) live on the order. Admin `/orders/:id` shows them with the timeline and a manual
note form. `mix kirbs.montonio.smoke` runs the sandbox checkout, see docs/montonio.md.

## Pickup points / shipping

`Kirbs.Shipping.PickupPoints.list(carrier)` and `.get(carrier, id)` (carrier `:omniva | :dpd |
:smartposti`, point = `%{id, name, carrier, address}`) delegate to the module in
`config :kirbs, :pickup_points_provider` (a `Kirbs.Shipping.PickupPoints.Provider`). Default:
`PickupPoints.Montonio` when Montonio is configured, else `PickupPoints.Static`. The checkout picker is
searchable (`PickupPoints.list(carrier, search, limit)`).

Shipping price: `Kirbs.Shipping.Rates` asks Montonio (`POST /shipping-methods/rates`, via
`Kirbs.Montonio.Shipping.FetchRates`) what the parcel costs under the store's contract and charges
the buyer exactly that. The items are described by `Item.parcel_size` / `weight_grams`; the dimensions
per size are assumptions in `Rates`. When the form is shown and again on submit the price is fetched;
if Montonio fails the checkout says so (production) rather than charging a guessed price. In the
Montonio sandbox, which cannot have carriers enabled, placeholder prices stand in.
`Order.submit` validates `pickup_point_id` through `PickupPoints.get/2` and snapshots the name.

## TODO(owner)

- Real sender address: `config :kirbs, :shop_mail, from: {"Kirbs", "kirbs@krister.ee"}`, and a
  production Swoosh adapter in `config/runtime.exs`.
- Check the parcel dimensions per `Item.parcel_size` in `Kirbs.Shipping.Rates`: they decide Montonio's price.
