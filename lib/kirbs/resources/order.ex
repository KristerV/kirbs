defmodule Kirbs.Resources.Order do
  @moduledoc """
  A shop order. Lifecycle:

      pending    the shopping cart: each item reserved for 1h from its add, not submitted yet
      reserved   checkout submitted, awaiting payment (manual: 72h hold)
      paid       payment confirmed; items are sold
      shipped    handed to the carrier (tracking number optional)
      delivered  delivered / picked up
      cancelled  released (expired or cancelled); items are available again

  Cart: one pending order per browser (`cart_key` from the session, see
  `Kirbs.Services.Orders.AddToCart`). Each cart item has its own deadline
  (`OrderItem.held_until`); the order's `reserved_until` is the oldest one. From submit on, all
  items share the order's payment hold.

  Public API for payment integrations (e.g. Montonio): `start/2` -> `submit/2` ->
  `set_montonio_ref/2` -> `mark_paid/1` | `cancel/2`. See docs/checkout.md.
  """
  use Ash.Resource,
    domain: Kirbs,
    data_layer: AshPostgres.DataLayer

  alias Kirbs.Resources.Order.Changes

  postgres do
    table "orders"
    repo Kirbs.Repo

    identity_wheres_to_sql unique_open_cart: "status = 'pending'"
  end

  code_interface do
    define :start, args: [:item_ids]
    define :get_cart, args: [:cart_key]
    define :add_item, args: [:item_id]
    define :remove_item, args: [:item_id]
    define :submit
    define :get, args: [:id]
    define :get_by_token, args: [:token]
    define :list_recent, args: []
    define :list_to_ship, args: []
    define :list_expired, args: []
    define :get_by_reference, args: [:reference]
    define :get_by_shipment_id, args: [:shipment_id]
    define :get_by_montonio_order_uuid, args: [:montonio_order_uuid]
    define :set_montonio_ref
    define :set_shipment
    define :note_payment_status
    define :flag_payment_conflict
    define :refund
    define :note_refund_status
    define :mark_paid, args: []
    define :mark_shipped
    define :mark_delivered, args: []
    define :deliver_in_person, args: []
    define :cancel
    define :expire
  end

  actions do
    default_accept [
      :buyer_name,
      :buyer_email,
      :buyer_phone,
      :delivery_method,
      :pickup_point_id,
      :payment_method
    ]

    defaults [:destroy]

    read :read do
      primary? true
    end

    read :get do
      get_by [:id]
      prepare build(load: [order_items: [item: :images]])
    end

    read :get_by_token do
      get? true
      argument :token, :string, allow_nil?: false
      filter expr(token == ^arg(:token))
      prepare build(load: [order_items: [item: :images]])
    end

    # The browser's open cart (expired or not; callers check `reserved_until`).
    read :get_cart do
      get? true
      argument :cart_key, :string, allow_nil?: false
      filter expr(cart_key == ^arg(:cart_key) and status == :pending)
      prepare build(load: [order_items: [item: [:images, :category]]])
    end

    read :get_by_reference do
      get? true
      argument :reference, :string, allow_nil?: false
      filter expr(reference == ^arg(:reference))
    end

    read :get_by_montonio_order_uuid do
      get? true
      argument :montonio_order_uuid, :string, allow_nil?: false
      filter expr(montonio_order_uuid == ^arg(:montonio_order_uuid))
    end

    read :get_by_shipment_id do
      get? true
      argument :shipment_id, :string, allow_nil?: false
      filter expr(montonio_shipment_id == ^arg(:shipment_id))
    end

    read :list_recent do
      prepare build(sort: [created_at: :desc], load: [:order_items])
    end

    # Paid but not yet shipped / handed over.
    read :list_to_ship do
      filter expr(status == :paid)
      prepare build(sort: [paid_at: :asc], load: [:order_items])
    end

    read :list_expired do
      filter expr(status in [:pending, :reserved] and reserved_until < now())
    end

    # Reserves the items (atomically, see Item.reserve) and opens a pending order.
    create :start do
      accept [:ab_visitor_id, :ab_assignments, :cart_key]
      argument :item_ids, {:array, :uuid}, allow_nil?: false, constraints: [min_length: 1]

      change Changes.ReserveItems
    end

    # Cart: reserves one more item for its own hour.
    update :add_item do
      require_atomic? false
      accept []
      argument :item_id, :uuid, allow_nil?: false

      change Changes.AddItem
    end

    # Cart: releases one item and drops it from the order.
    update :remove_item do
      require_atomic? false
      accept []
      argument :item_id, :uuid, allow_nil?: false

      change Changes.RemoveItem
    end

    # Buyer submitted checkout: contact + delivery. Prices the shipping, moves to :reserved and
    # extends the hold while the buyer pays at Montonio.
    update :submit do
      require_atomic? false

      accept [
        :buyer_name,
        :buyer_email,
        :buyer_phone,
        :delivery_method,
        :pickup_point_id
      ]

      validate attribute_equals(:status, :pending), message: "tellimus ei ole enam avatud"

      validate present(:buyer_name), message: "palun sisesta nimi"
      validate present(:buyer_email), message: "palun sisesta e-post"
      validate present(:buyer_phone), message: "palun sisesta telefoninumber"
      validate present(:delivery_method), message: "vali kättesaamise viis"

      validate match(:buyer_email, ~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/),
        message: "ei ole korrektne e-posti aadress"

      change Changes.ApplyCheckout

      change {Changes.RecordEvent, kind: :status_changed, summary: :submitted}
    end

    update :set_montonio_ref do
      require_atomic? false
      accept [:montonio_order_ref, :montonio_payment_url]

      change {Changes.RecordEvent, kind: :payment_created, summary: :payment_created}
    end

    # Records the latest Montonio payment status (pending / unknown updates) without changing state.
    update :note_payment_status do
      require_atomic? false
      accept [:last_montonio_status, :montonio_order_uuid, :montonio_payment_method]
    end

    # Montonio shipment bookkeeping (creation result, webhook updates, last error).
    update :set_shipment do
      require_atomic? false

      accept [
        :montonio_shipment_id,
        :shipment_status,
        :shipment_label_url,
        :shipment_error,
        :tracking_number,
        :tracking_url,
        :drop_off_pin
      ]

      change Changes.RecordShipmentEvents
    end

    # A payment arrived that cannot be fulfilled (item sold elsewhere): leave a note for the
    # admin, who has to refund manually in the Montonio partner system.
    update :flag_payment_conflict do
      require_atomic? false
      accept [:cancel_reason]

      change {Changes.RecordEvent, kind: :error, summary: :cancel_reason}
    end

    # Admin cancels a paid, not yet shipped order and refunds the buyer
    # (`Kirbs.Services.Orders.RefundOrder` asks Montonio first and passes the refund in).
    # Also retries a refund Montonio rejected. Items stay sold (relist them by hand if needed).
    # `cancel_reason` is the message the buyer gets in the refund email. `email_buyer: false`
    # skips that email (staff already wrote to the buyer themselves).
    update :refund do
      require_atomic? false
      accept [:cancel_reason, :montonio_refund_uuid, :refund_status]

      argument :email_buyer, :boolean, default: true, allow_nil?: false

      validate fn changeset, _context ->
        case changeset.data do
          %{status: :paid} -> :ok
          %{payment_status: :refund_failed} -> :ok
          _ -> {:error, field: :status, message: "ainult tasutud tellimust saab tagastada"}
        end
      end

      change set_attribute(:status, :cancelled)
      change set_attribute(:cancelled_at, &DateTime.utc_now/0)
      change set_attribute(:refund_failure_reason, nil)
      change Changes.SetRefundedAmount
      change Changes.ApplyRefundStatus

      change {Changes.RecordEvent, kind: :refund_recorded, summary: :refund}
      change {Changes.EnqueueEmail, kind: :refunded}, where: [argument_equals(:email_buyer, true)]
    end

    # Montonio refund webhook: the refund's new status. A rejected refund tells the staff.
    update :note_refund_status do
      require_atomic? false
      accept [:refund_status, :refund_failure_reason]

      change Changes.ApplyRefundStatus
      change {Changes.RecordEvent, kind: :refund_webhook, summary: :refund_status}
      change Changes.NotifyRefundFailed
    end

    # Payment confirmed (admin for manual, webhook for Montonio). Sells the items.
    # Fails cleanly when the order was already paid or an item was sold elsewhere.
    update :mark_paid do
      require_atomic? false

      accept [
        :montonio_order_uuid,
        :montonio_payment_method,
        :amount_paid_cents,
        :currency,
        :last_montonio_status
      ]

      change {Changes.LockOrder, statuses: [:reserved, :cancelled], unpaid: true}

      validate attribute_in(:status, [:reserved, :cancelled]),
        message: "tellimust ei saa tasutuks märkida"

      validate attribute_does_not_equal(:payment_status, :paid), message: "on juba tasutud"

      change set_attribute(:status, :paid)
      change set_attribute(:payment_status, :paid)
      change set_attribute(:paid_at, &DateTime.utc_now/0)
      change set_attribute(:cancelled_at, nil)
      change set_attribute(:cancel_reason, nil)
      change Changes.SellItems

      change {Changes.RecordEvent, kind: :payment_paid, summary: :paid}

      change {Changes.EnqueueEmail, kind: :paid}
      change {Changes.EnqueueEmail, kind: :new_order}
      change Changes.EnqueueDiscordNotice
      change Changes.TrackPaid
      change Changes.EnqueueShipment
    end

    update :mark_shipped do
      require_atomic? false
      accept [:tracking_number, :tracking_url]

      validate attribute_equals(:status, :paid), message: "tellimus ei ole tasutud"

      change set_attribute(:status, :shipped)
      change set_attribute(:fulfillment, :carrier)
      change set_attribute(:shipped_at, &DateTime.utc_now/0)
      change {Changes.RecordEvent, kind: :status_changed, summary: "Order shipped"}
      change {Changes.EnqueueEmail, kind: :shipped}
    end

    # Admin handed the items to the buyer, no carrier: done right away, no "on the way" email.
    # Shipping stays charged; an already created Montonio label is noted as unused.
    update :deliver_in_person do
      require_atomic? false
      accept []

      validate attribute_equals(:status, :paid), message: "tellimus ei ole tasutud"

      change set_attribute(:status, :delivered)
      change set_attribute(:fulfillment, :in_person)
      change set_attribute(:shipped_at, &DateTime.utc_now/0)
      change set_attribute(:delivered_at, &DateTime.utc_now/0)
      change {Changes.RecordEvent, kind: :status_changed, summary: :in_person}
    end

    update :mark_delivered do
      require_atomic? false
      accept []

      validate attribute_in(:status, [:paid, :shipped])

      change set_attribute(:status, :delivered)
      change set_attribute(:delivered_at, &DateTime.utc_now/0)
      change {Changes.RecordEvent, kind: :status_changed, summary: "Order delivered"}
    end

    # The expiry job: cancels an unpaid order only if, under the row lock, its hold is still
    # expired (a checkout submit may have extended it since the job read the order).
    update :expire do
      require_atomic? false
      accept []

      change {Changes.LockOrder, statuses: [:pending, :reserved], expired: true}
      change set_attribute(:cancel_reason, "aegunud")
      change set_attribute(:status, :cancelled)
      change set_attribute(:cancelled_at, &DateTime.utc_now/0)
      change Changes.ReleaseItems

      change {Changes.RecordEvent, kind: :status_changed, summary: :cancelled}
    end

    # Only unpaid orders. Releases the items.
    update :cancel do
      require_atomic? false
      accept [:cancel_reason, :payment_failure_reason, :last_montonio_status]

      change {Changes.LockOrder, statuses: [:pending, :reserved]}

      validate attribute_in(:status, [:pending, :reserved]),
        message: "tasutud tellimust ei saa tühistada"

      change set_attribute(:status, :cancelled)
      change set_attribute(:cancelled_at, &DateTime.utc_now/0)
      change Changes.ReleaseItems

      change {Changes.RecordEvent, kind: :status_changed, summary: :cancelled}
    end
  end

  attributes do
    uuid_primary_key :id

    # Public, unguessable handle for the confirmation page (/order/:token).
    attribute :token, :string do
      allow_nil? false
      writable? false

      default fn -> Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false) end
    end

    # Human reference, also the bank-transfer reference number.
    attribute :reference, :string do
      allow_nil? false
      writable? false

      default fn -> "K" <> Integer.to_string(Enum.random(1_000_000..9_999_999)) end
    end

    attribute :status, :atom do
      allow_nil? false
      default :pending
      constraints one_of: [:pending, :reserved, :paid, :shipped, :delivered, :cancelled]
    end

    attribute :buyer_name, :string
    attribute :buyer_email, :string
    attribute :buyer_phone, :string

    attribute :delivery_method, :atom do
      constraints one_of: [
                    :omniva_parcel_machine,
                    :dpd_parcel_machine,
                    :smartposti_parcel_machine
                  ]
    end

    attribute :pickup_point_id, :string
    attribute :pickup_point_name, :string

    attribute :pickup_point_carrier, :atom do
      constraints one_of: [:omniva, :dpd, :smartposti]
    end

    attribute :items_total_cents, :integer, allow_nil?: false, constraints: [min: 0]
    attribute :shipping_cents, :integer, allow_nil?: false, default: 0, constraints: [min: 0]
    attribute :total_cents, :integer, allow_nil?: false, constraints: [min: 0]

    attribute :payment_method, :atom do
      allow_nil? false
      default :montonio
      constraints one_of: [:montonio]
    end

    attribute :payment_status, :atom do
      allow_nil? false
      default :unpaid
      constraints one_of: [:unpaid, :paid, :failed, :refund_pending, :refund_failed, :refunded]
    end

    attribute :montonio_order_ref, :string
    attribute :montonio_payment_url, :string

    # Payment facts reported by Montonio (verified token claims).
    attribute :montonio_order_uuid, :string
    attribute :montonio_payment_method, :string
    attribute :amount_paid_cents, :integer, constraints: [min: 0]
    attribute :currency, :string, allow_nil?: false, default: "EUR"
    attribute :refunded_cents, :integer, constraints: [min: 0]
    attribute :refunded_at, :utc_datetime_usec

    # Montonio refund (Kirbs.Services.Orders.RefundOrder): its uuid, raw status (PENDING,
    # PROCESSING, SUCCESSFUL, REJECTED, CANCELED) and why it was rejected.
    attribute :montonio_refund_uuid, :string
    attribute :refund_status, :string
    attribute :refund_failure_reason, :string
    attribute :payment_failure_reason, :string
    attribute :last_montonio_status, :string

    attribute :reserved_until, :utc_datetime_usec
    attribute :paid_at, :utc_datetime_usec
    attribute :shipped_at, :utc_datetime_usec
    attribute :delivered_at, :utc_datetime_usec
    attribute :cancelled_at, :utc_datetime_usec
    attribute :cancel_reason, :string

    # How the order actually reached the buyer (nil until it left our hands). delivery_method
    # stays what the buyer chose at checkout.
    attribute :fulfillment, :atom do
      constraints one_of: [:carrier, :in_person]
    end

    attribute :tracking_number, :string
    attribute :tracking_url, :string

    # Montonio Shipping (see Kirbs.Services.Orders.CreateMontonioShipment).
    attribute :montonio_shipment_id, :string
    attribute :shipment_status, :string
    attribute :shipment_label_url, :string
    attribute :shipment_error, :string

    # Code that opens a parcel machine door for drop-off (SmartPosti, DPD). SmartPosti only
    # issues one when the shipment carries a locker size.
    attribute :drop_off_pin, :string

    # Session key of the browser whose cart this is (only meaningful while pending).
    attribute :cart_key, :string

    # Funnel attribution, so a webhook-confirmed payment can still be tracked (docs/tracking.md).
    attribute :ab_visitor_id, :string
    attribute :ab_assignments, :map

    create_timestamp :created_at
    update_timestamp :updated_at
  end

  relationships do
    has_many :order_items, Kirbs.Resources.OrderItem
    has_many :events, Kirbs.Resources.OrderEvent
  end

  identities do
    identity :unique_token, [:token]
    identity :unique_reference, [:reference]
    identity :unique_montonio_order_ref, [:montonio_order_ref]
    identity :unique_montonio_shipment_id, [:montonio_shipment_id]
    identity :unique_open_cart, [:cart_key], where: expr(status == :pending)
  end
end
