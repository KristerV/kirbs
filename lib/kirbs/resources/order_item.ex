defmodule Kirbs.Resources.OrderItem do
  @moduledoc "One purchased item on an Order, with title and price snapshotted at reservation time."
  use Ash.Resource,
    domain: Kirbs,
    data_layer: AshPostgres.DataLayer

  alias Kirbs.Resources.OrderItem.Changes

  postgres do
    table "order_items"
    repo Kirbs.Repo

    references do
      reference :order, on_delete: :delete
      reference :item, on_delete: :restrict
    end
  end

  code_interface do
    define :create
    define :set_held_until, args: [:held_until]
    define :mark_packed, args: []
    define :unmark_packed, args: []
  end

  actions do
    default_accept [:order_id, :item_id, :title, :price_cents, :held_until]

    defaults [:create, :destroy]

    read :read do
      primary? true
    end

    # Checkout submitted: every item now shares the order's payment hold.
    update :set_held_until do
      accept [:held_until]
    end

    # Admin packing checklist on the order page; each tick is logged on the order timeline.
    update :mark_packed do
      require_atomic? false
      accept []
      change set_attribute(:packed_at, &DateTime.utc_now/0)
      change {Changes.RecordPackingEvent, verb: "Packed"}
    end

    update :unmark_packed do
      require_atomic? false
      accept []
      change set_attribute(:packed_at, nil)
      change {Changes.RecordPackingEvent, verb: "Unpacked"}
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :title, :string, allow_nil?: false
    attribute :price_cents, :integer, allow_nil?: false, constraints: [min: 0]

    # This item's own hold deadline (= Item.reserved_until while the order holds it). In a
    # cart every item has its own hour; nil on orders from before carts (use the order's).
    attribute :held_until, :utc_datetime_usec

    # Ticked off on the admin order page while packing the parcel.
    attribute :packed_at, :utc_datetime_usec

    create_timestamp :created_at
  end

  relationships do
    belongs_to :order, Kirbs.Resources.Order, allow_nil?: false
    belongs_to :item, Kirbs.Resources.Item, allow_nil?: false
  end

  identities do
    identity :unique_order_item, [:order_id, :item_id]
  end
end
