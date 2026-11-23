defmodule Kirbs.Resources.Order.Changes.AddItem do
  @moduledoc """
  `Order.add_item`: under the order row lock, reserves one more item for its own hour
  (`Kirbs.Orders.Config.reservation_deadline/0`) and snapshots it into an OrderItem. The
  items already in the cart keep their deadlines, so the order's `reserved_until` (the oldest
  item's) does not move. Fails when the cart is no longer open, its oldest item has run out
  (prune it first, `Kirbs.Services.Orders.PruneCart`) or the item is not reservable.
  """
  use Ash.Resource.Change

  alias Kirbs.Orders.Config
  alias Kirbs.Resources.Order.Changes.{LockOrder, ReserveItems}

  @impl true
  def change(changeset, _opts, _context) do
    item_id = Ash.Changeset.get_argument(changeset, :item_id)

    changeset
    |> Ash.Changeset.before_action(fn changeset ->
      changeset |> LockOrder.lock(statuses: [:pending]) |> add(item_id)
    end)
    |> Ash.Changeset.after_action(fn changeset, order ->
      with {:ok, _} <- ReserveItems.create_order_item(order, changeset.context.added_item) do
        {:ok, order}
      end
    end)
  end

  defp add(%{valid?: false} = changeset, _item_id), do: changeset

  defp add(changeset, item_id) do
    order = changeset.data

    with :ok <- open(order),
         {:ok, [item]} <- ReserveItems.reserve_all([item_id], Config.reservation_deadline()) do
      total = order.items_total_cents + ReserveItems.price_cents(item)

      changeset
      |> Ash.Changeset.force_change_attribute(:items_total_cents, total)
      |> Ash.Changeset.force_change_attribute(:total_cents, total)
      |> Ash.Changeset.put_context(:added_item, item)
    else
      {:error, message} -> Ash.Changeset.add_error(changeset, field: :item_id, message: message)
    end
  end

  defp open(order) do
    if DateTime.compare(order.reserved_until, DateTime.utc_now()) == :gt,
      do: :ok,
      else: {:error, "ostukorvi aeg on läbi"}
  end
end
