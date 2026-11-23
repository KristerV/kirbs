defmodule Kirbs.Resources.Order.Changes.RemoveItem do
  @moduledoc """
  `Order.remove_item`: under the order row lock, releases one item of an open cart (only if
  still held with its own deadline), deletes its OrderItem, lowers the totals and moves the
  order's `reserved_until` to the oldest remaining item's deadline.
  """
  use Ash.Resource.Change

  alias Kirbs.Resources.Item
  alias Kirbs.Resources.Order.Changes.LockOrder

  @impl true
  def change(changeset, _opts, _context) do
    item_id = Ash.Changeset.get_argument(changeset, :item_id)

    Ash.Changeset.before_action(changeset, fn changeset ->
      changeset |> LockOrder.lock(statuses: [:pending]) |> remove(item_id)
    end)
  end

  defp remove(%{valid?: false} = changeset, _item_id), do: changeset

  defp remove(changeset, item_id) do
    order = Ash.load!(changeset.data, :order_items)
    {removed, rest} = Enum.split_with(order.order_items, &(&1.item_id == item_id))

    case removed do
      [] ->
        Ash.Changeset.add_error(changeset, field: :item_id, message: "eset ei ole ostukorvis")

      [order_item | _] ->
        held_until = order_item.held_until || order.reserved_until

        with {:ok, item} <- Item.get(item_id),
             {:ok, _} <- Item.release_reservation(item, held_until),
             :ok <- Ash.destroy(order_item) do
          total = order.items_total_cents - order_item.price_cents

          changeset
          |> Ash.Changeset.force_change_attribute(:items_total_cents, total)
          |> Ash.Changeset.force_change_attribute(:total_cents, total)
          |> Ash.Changeset.force_change_attribute(:reserved_until, oldest(rest, order))
        else
          {:error, error} -> Ash.Changeset.add_error(changeset, error)
        end
    end
  end

  # An emptied cart keeps its deadline (RemoveFromCart deletes it).
  defp oldest([], order), do: order.reserved_until

  defp oldest(rest, order),
    do: rest |> Enum.map(&(&1.held_until || order.reserved_until)) |> Enum.min(DateTime)
end
