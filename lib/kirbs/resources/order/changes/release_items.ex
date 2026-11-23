defmodule Kirbs.Resources.Order.Changes.ReleaseItems do
  @moduledoc """
  `Order.cancel` / `Order.expire`: makes the order's items available again, but only those still
  held with their deadline in this order (a newer buyer's reservation is never touched).
  """
  use Ash.Resource.Change

  alias Kirbs.Resources.Item

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, order ->
      held_until = order.reserved_until
      order = Ash.load!(order, :order_items)

      Enum.reduce_while(order.order_items, {:ok, order}, fn order_item, acc ->
        with {:ok, item} <- Item.get(order_item.item_id),
             {:ok, _} <- Item.release_reservation(item, order_item.held_until || held_until) do
          {:cont, acc}
        else
          {:error, error} -> {:halt, {:error, error}}
        end
      end)
    end)
  end
end
