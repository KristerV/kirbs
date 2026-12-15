# Montonio integration

Payments (Stargate API) and shipping (Shipping v2 API). Wired into the shop; no
real call has ever been made. Everything below was written from
docs.montonio.com (Stargate "orders" guide, Shipping v2 guides for shipments,
labels, webhooks, shipping-methods, sandbox).

## Credentials

1. Create a Montonio partner account at https://partner.montonio.com and a store.
2. Partner system > Stores > your store > API keys: copy the **Access key** and **Secret key**.
   The same pair signs payment orders and shipping calls.
3. Enable bank payments (payment initiation) for the store and, for shipping,
   enable the carriers (Omniva, Smartpost/Itella, DPD...). For testing turn on
   test mode and activate carriers with dummy credentials.
4. Sandbox keys come from the sandbox partner system (https://sandbox-partner.montonio.com).
   Payments sandbox and shipping sandbox use separate hosts; keys are separate from production.

## Env vars (read in `config/runtime.exs`)

| var | meaning |
| --- | --- |
| `MONTONIO_ACCESS_KEY` | access key |
| `MONTONIO_SECRET_KEY` | secret key (HS256 signing key) |
| `MONTONIO_ENV` | `sandbox` (default) or `production` |

Not required at boot. Without keys every service returns
`{:error, :montonio_not_configured}` and the daily job is a no-op.
Other keys of `config :kirbs, :montonio` (all optional): `payment_handler`,
`shipment_handler`, `carriers` (default `["omniva","smartpost","dpd"]`),
`return_redirect` (optional override; default resolves `/order/:token`),
`stargate_base_url`, `shipping_base_url`.

Hosts: Stargate `https://sandbox-stargate.montonio.com/api` / `https://stargate.montonio.com/api`;
Shipping `https://sandbox-shipping.montonio.com/api/v2` / `https://shipping.montonio.com/api/v2`.

## What is implemented

- `Kirbs.Montonio.Config`, `.Jwt` (JOSE, HS256, verify rejects bad signature, `alg: none`, expiry beyond 5 min leeway), `.Client` (Req; tests use `Req.Test` stub `Kirbs.Montonio`).
- `Kirbs.Montonio.Payments.CreateOrder.run(params)` -> `{:ok, %{payment_url, montonio_order_uuid}}`. Params are plain maps with integer cents (see moduledoc). Method `paymentInitiation`, country EE, locale `et`, currency EUR. Line items must sum to `total_cents` (add shipping as a line item).
- `Kirbs.Montonio.Payments.VerifyOrderToken.run(token)` -> `{:ok, %{merchant_reference, payment_status (:paid|:pending|:failed|:cancelled|:unknown), montonio_order_uuid, ...}}`. Also checks `accessKey`.

- Endpoints (no session/CSRF; auth is the signed JWT):
  - `POST /webhooks/montonio` body `{"orderToken": jwt}`; 200 ok/duplicate, 401 bad token, 500 handler error (Montonio retries 13x/48h).
  - `POST /webhooks/montonio/shipping` body `{"payload": jwt}`.
  - `GET /checkout/montonio/return?order-token=jwt`: verifies, notifies handler, redirects to `return_redirect`.
- Behaviours `Kirbs.Montonio.PaymentHandler` (`handle_payment_update(merchant_reference, status)`) and `Kirbs.Montonio.ShipmentHandler` (`handle_shipment_update(event)`), default `...Logging` implementations.
- `Kirbs.Shipping.MontonioPickupPoints` (`list(carrier:, country: "EE", search:, type:)`, `get(id)`, `refresh/1`), ETS cache in `Kirbs.Montonio.Store` (pickup points only), lazily filled, refreshed by `Kirbs.Jobs.RefreshMontonioPickupPointsJob` (cron `0 5 * * *`). Points: `%{id, name, type, street_address, locality, postal_code, carrier}`.
- `Kirbs.Montonio.Shipping.CreateShipment.run(params)` -> `{:ok, %{shipment_id, status, carrier_code, tracking_numbers, tracking_links}}`; `FetchLabel.run(%{shipment_ids: [...]})` -> `{:ok, pdf_url}`.

## Final flow (wired into the shop)

Everything below is implemented and covered by Req.Test stubs (no real call has been made yet).

1. **Checkout** (`ShopLive.Checkout`): Montonio is the only payment method. Without
   `Kirbs.Montonio.Config.configured?/0` nothing is reserved and the page says payments are unavailable.
   Submit calls `Order.submit` (30 min hold),
   then `Services.Orders.StartMontonioPayment.run/1`: `Payments.CreateOrder` with
   `merchant_reference = order.reference` (unique, "K1234567"), items + shipping as line items,
   `Order.set_montonio_ref`, redirect (external) to `payment_url`. If Montonio is unreachable the order
   is cancelled (item released) and the buyer sees `#checkout-payment-failed` with a retry link.
2. **Payment result**: `Kirbs.Montonio.OrderPaymentHandler` (default `payment_handler`), fed by the
   webhook and the browser return. `PAID` -> `Order.mark_paid` (no-op when already paid; accepts a late
   payment of a cancelled/expired order if the item is still free; if the item was sold meanwhile the
   order gets `cancel_reason` "PAID IN MONTONIO BUT NOT FULFILLABLE - refund manually ..." and the update
   is acknowledged). `FAILED`/`CANCELLED` -> `Order.cancel` while unpaid. `PENDING`/unknown -> no-op.
3. **Return page**: `/checkout/montonio/return` resolves the order by reference and redirects to
   `/order/:token`, which polls every 3 s while a Montonio order is still `reserved` (webhook may lag).
4. **Pickup points**: `config :kirbs, :pickup_points_provider` wins if set; otherwise
   `PickupPoints.Montonio` (cached Montonio data) when configured, else `PickupPoints.Static`.
   Checkout has a search box (name/address substring, max 50 shown); `Order.submit` validates the id
   with `provider.get/2`.
5. **Shipping price**: Montonio's own price via `POST /shipping-methods/rates`
   (`Montonio.Shipping.FetchRates`), passed on to the buyer without markup. `Kirbs.Shipping.Rates`
   describes the items (dimensions per `Item.parcel_size`, weight) and, in sandbox only, falls back to
   placeholder prices because sandbox stores cannot have carriers enabled. Production never guesses.
6. **Shipment**: `Order.mark_paid` enqueues `Kirbs.Jobs.CreateMontonioShipmentJob` for Montonio-paid
   parcel-machine orders. `Services.Orders.CreateMontonioShipment` is idempotent (skips if
   `montonio_shipment_id` is set), stores shipment id/status/tracking, or stores `shipment_error` and lets
   Oban retry (5 attempts).
7. **Admin** `/orders/shipping`: per Montonio order shows shipment status, tracking and error, with
   "Create/Retry shipment", "Prepare label" (FetchLabel) and "Download label" (PDF link).
   `/orders/:id`: "Cancel and refund" (paid orders) takes a message for the buyer and runs
   `Kirbs.Services.Orders.RefundOrder`: `POST /refunds` (`Montonio.Payments.CreateRefund`, JWT with
   `orderUuid`, `amount` in euros, random `idempotencyKey`; Montonio refuses refunds above the
   refundable amount, so a repeat can't pay twice). Only if Montonio accepts is the order cancelled
   (`payment_status: :refund_pending`, `montonio_refund_uuid`, `refund_status`) and the buyer emailed
   (`order_refunded`, reply-to staff). A refusal (e.g. bank payment not settled yet, ~1 business day)
   changes nothing, is logged as an `error` event and shown to the admin. Items stay sold.
   Refund webhook: Montonio posts `{"refundToken": jwt}` to the same `/webhooks/montonio`
   (`Montonio.Payments.ApplyRefundUpdate`): SUCCESSFUL -> `:refunded`, REJECTED/CANCELED ->
   `:refund_failed` + staff email (`staff_refund_failed`) and a "Retry refund" form. Replays are
   deduped by event `refund_webhook` with external id `<refundUuid>:<status>`.
8. **Shipping webhook**: `Kirbs.Montonio.OrderShipmentHandler` finds the order by shipment id, falling
   back to `merchant_reference`; stores status/tracking/label url/errors; `inTransit`,
   `awaitingCollection` or `delivered` -> `Order.mark_shipped` (sends the shipped email); `delivered` ->
   `Order.mark_delivered`. The status names are assumptions, verify in sandbox.

New Order columns: `montonio_shipment_id` (unique), `shipment_status`, `shipment_label_url`,
`shipment_error` (tracking uses the existing `tracking_number`/`tracking_url`).

## Audit trail and payment facts

`Kirbs.Resources.OrderEvent` (`order_events`) is an append-only timeline per order: `kind`
(payment_created, payment_webhook, payment_return, payment_paid, payment_failed, payment_cancelled,
shipment_created, shipment_webhook, label_created, status_changed, refund_recorded, refund_webhook, manual_note,
error), `source` (montonio_webhook, montonio_return, api, admin, system), `occurred_at`, `summary`,
`payload` (verified JWT claims / API result, secret-looking keys redacted by `Kirbs.Montonio.RedactPayload`)
and optional `external_id`.

- Order actions (submit, set_montonio_ref, mark_paid, cancel, refund, set_shipment, mark_shipped,
  mark_delivered, flag_payment_conflict) append their event in the same transaction
  (`Order.Changes.RecordEvent`, `RecordShipmentEvents`). Callers say who acted with
  `context: %{event_source: :admin}` (default `:system`).
- Webhook idempotency is persisted: unique `(kind, external_id)` where external_id is set. Payment receipt
  id is `<reference>:<RAW_STATUS>` (kind payment_webhook or payment_return), shipping receipt id is the
  Montonio `eventId`. A replay finds the event, does nothing and answers 200. The receipt is written after
  the state change succeeded, so a failed handler (HTTP 500) leaves no receipt and Montonio's retry is processed.
- Invalid-signature webhooks are only logged; verified ones for unknown references are logged as warnings and
  not persisted (`order_id` is required).
- New Order columns: `montonio_order_uuid`, `montonio_payment_method`, `amount_paid_cents`, `currency`
  (default EUR), `refunded_cents`, `refunded_at`, `payment_failure_reason`, `last_montonio_status`
  (`paid_at` already existed). They are filled from the verified token claims by `OrderPaymentHandler`.
- Admin: `/orders/:id` shows buyer, delivery, payment, shipment facts and the timeline (oldest first) with an
  "Add note" form (`manual_note`). Every row in `/orders` links to it.

## Owner checklist

Partner system (https://partner.montonio.com, sandbox: https://sandbox-partner.montonio.com):
- [ ] Create the store, copy Access key + Secret key (separate sandbox and production keys).
- [ ] Enable bank payments (payment initiation) for the store.
- [ ] Shipping: enable carriers Omniva, SmartPosti (Montonio code `smartpost`), DPD; fill in sender
      details; in sandbox use test mode with dummy carrier credentials.
- [ ] Register the shipping webhook: URL `https://<host>/webhooks/montonio/shipping`, events
      `shipment.registered`, `shipment.registrationFailed`, `shipment.statusUpdated`,
      `shipment.labelsCreated`, `labelFile.ready`, `labelFile.creationFailed` (partner system, or
      `POST {shipping_base}/webhooks`).
- [ ] Payment webhook needs no registration (`https://<host>/webhooks/montonio` is sent per order);
      the return URL is `https://<host>/checkout/montonio/return`.
- [ ] Refunds: enable "Bank payment refunds" for the store (payment initiation needs it), then use
      "Cancel and refund" on the order page.

App / env (fly secrets): `MONTONIO_ACCESS_KEY`, `MONTONIO_SECRET_KEY`, `MONTONIO_ENV` (`sandbox` or
`production`). Without them checkout is closed. Also set `PHX_HOST`/endpoint url correctly (return and webhook URLs are built from it).

End-to-end in sandbox:
1. Set sandbox env vars, deploy publicly (fly, or ngrok with `PHX_HOST` set).
2. `Kirbs.Shipping.MontonioPickupPoints.refresh()`; check the checkout picker lists points and searching works.
3. Buy an item choosing Montonio + Omniva machine; pay with the sandbox bank; expect redirect to
   `/order/:token` showing "paid" within seconds (webhook) and a `shipped`-less paid order.
4. Check `/orders/shipping`: shipment created (or error + retry), "Prepare label" then "Download label".
5. Wait for / trigger sandbox status events; order moves to shipped (email) and delivered.
6. Repeat and cancel at the bank: order becomes cancelled, item available again.
7. Tamper a webhook token with curl: expect 401. Only then switch to production keys.

## Assumptions / unverified

- Shipping base URL: overview says `api.shipping.montonio.com`, guides say `shipping.montonio.com/api/v2`. We use the guides.
- Carrier codes `omniva`, `smartpost`, `dpd` (docs only show `smartpost`, `venipak`; Omniva appears in a response sample).
- Pickup point endpoint takes lowercase `carrierCode`/`countryCode`; we send lowercase.
- Pickup point response shape taken from the guide; pagination not mentioned, so none handled.
- Webhook payment status values beyond PAID/PENDING/FAILED/CANCELLED map to `:unknown`.
- `labelFile.*` webhooks: we assume `data.labelFileUrl`.
- Shipping webhook dedupe key is `eventId` (fallback shipment:type:status); payment key is `<reference>:<RAW_STATUS>` per source.
- Payment token claims used for the facts: `uuid`, `paymentMethod`, `grandTotal` (euros, float; converted to cents), `currency`. Names are from the docs sample; the full claims are kept in the event payload so anything else can be read there.
- Shipment statuses `inTransit`, `awaitingCollection`, `delivered` and the `receiver` phone split (`+372` default) are guesses.
- Payment webhook IP allowlist (35.156.245.42, 35.156.159.169) is not enforced; JWT verification is the guard.
- Phone numbers: Montonio wants `phoneCountryCode` like `+372` for shipments; Stargate `phoneCountry` style is unspecified (pass what the docs example shows, e.g. `EE`/`372` to be checked in sandbox).
- Shipment product `currency` is hard-coded EUR.

## End-to-end sandbox test

One command once the keys exist (no credentials are stored in the repo):

1. Export the sandbox keys (partner system > sandbox store > API keys, https://sandbox-partner.montonio.com):

       export MONTONIO_ACCESS_KEY=<sandbox access key>
       export MONTONIO_SECRET_KEY=<sandbox secret key>
       export MONTONIO_ENV=sandbox

2. Start the server in one terminal so the return URL works: `PORT=4010 mix phx.server`
   (`PHX_HOST`/endpoint url decides the return and webhook URLs sent to Montonio; for local use
   http://localhost:4010).
3. In another terminal: `mix kirbs.montonio.smoke`. It creates a dev test item if none is available
   (dev seed), opens an order, submits it with an Omniva parcel machine
   from the pickup point list (fails if there are none), starts the Montonio payment and prints the
   sandbox payment URL plus next steps. Without keys it prints these instructions and exits non-zero.
4. Open the URL and pay with the sandbox bank. You land on `/checkout/montonio/return`, which verifies the
   order token and drives the same `OrderPaymentHandler` as the webhook, then redirects to `/order/:token`
   (paid). So payment completion can be tested without any webhook.
5. `mix kirbs.montonio.smoke --check K1234567` (the printed reference) shows the order, payment facts
   (paid_at, amount_paid_cents, montonio_order_uuid, payment method) and the event timeline. The same is at
   http://localhost:4010/orders -> click the reference.
6. Webhooks cannot reach localhost. To test them (`/webhooks/montonio`, and shipping events), expose the
   server with `ngrok http 4010` or `cloudflared tunnel --url http://localhost:4010`, restart the server with
   `PHX_HOST=<tunnel host>` so the notification URL points to the tunnel, and register the shipping webhook
   URL `https://<tunnel host>/webhooks/montonio/shipping` in the partner system. Replays show as one
   `payment_webhook` event only.
7. Cancel at the bank and repeat to check `payment_cancelled` / `payment_failed`; tamper a token with curl
   for the 401.

Not verified against the real API: all claim names in the payment token beyond `paymentStatus` and
`merchantReference` (the facts fall back to nil when a claim is absent), the shipment status names, and the
exact response shapes. The full claims land in the event payload to adjust the extraction.

## Sandbox test checklist (owner)

1. Set sandbox keys in env, `MONTONIO_ENV=sandbox`, expose the app publicly (ngrok/fly) so webhooks arrive.
2. `Kirbs.Montonio.Payments.CreateOrder.run/1` from a console with a 1 EUR order; open `payment_url`, pay with the sandbox bank, confirm redirect to `/checkout/montonio/return` and the webhook log line "Montonio payment update ... paid".
3. Repeat and cancel; expect `:cancelled`/`:failed`.
4. Replay the webhook with curl using a tampered token; expect 401.
5. `Kirbs.Shipping.MontonioPickupPoints.refresh()`; check counts per carrier, try `list(carrier: "omniva", search: "tallinn")`.
6. `CreateShipment.run/1` with a returned pickup point id; confirm `shipment.registered` webhook, then `FetchLabel.run/1` returns a PDF url.
7. Register the shipping webhook and confirm `shipment.statusUpdated` yields tracking numbers.
8. Switch to production keys only after all of the above.

## Verified against the real sandbox (2026-10-08)

Run end to end in a browser with the sandbox keys (shop → checkout → Montonio sandbox bank → return):

- **Payments (Stargate sandbox) work.** `POST /api/orders` returns a `paymentUrl` on
  `sandbox-gateway.montonio.com`; paying with a sandbox bank returns to `/checkout/montonio/return`
  with a signed `order-token`. Verified claims: `merchantReference`, `paymentStatus` (`PAID`),
  `uuid`, `paymentMethod` (`paymentInitiation`), `grandTotal`, `currency`. The order was marked paid,
  the item sold, and `paid_at`, `amount_paid_cents`, `montonio_order_uuid` and the event timeline saved.
- **`notificationUrl` is required and must be a public URL.** Montonio answers 400
  "notificationUrl must be a valid non-local URL" for `localhost` and also when it is missing.
  In dev we send an inert placeholder (`https://example.com/webhooks/montonio`) and rely on the
  return URL. To receive real webhooks locally set
  `config :kirbs, :montonio, notification_base_url: "https://<ngrok-or-cloudflared-host>"`.
- **Dev URLs follow `PORT`.** `config/dev.exs` builds the endpoint `url:` from `PORT`, so return URLs
  point at the port the server really runs on (4010 when 4000 is taken).
- **The Shipping API answered 401 for the sandbox keys** on both `sandbox-shipping.montonio.com/api/v2`
  and `shipping.montonio.com/api/v2` (JWT built exactly as documented: HS256, `access_key`, `exp`).
  Montonio's shipping docs say shipping keys come with a signed agreement, so these keys are
  payments-only. Consequences:
  - pickup points, shipment creation, labels and tracking are still **unverified** against real Montonio;
  - in sandbox the checkout falls back to the static parcel-machine list (never in production);
  - after a Montonio payment the shipment job records the 401 as an `error` event and `shipment_error`
    on the order (visible in `/orders/:id`), and the order stays paid. Create the shipment manually
    from `/orders/shipping` once shipping keys exist.
- Carrier codes (`omniva`, `smartpost`, `dpd`) and shipment/label webhook shapes remain unverified.
