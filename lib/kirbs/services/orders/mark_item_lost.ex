defmodule Kirbs.Services.Orders.MarkItemLost do
  @moduledoc """
  Admin marks one item of a cancelled order as lost (e.g. it could not be found when packing,
  so the order was refunded). The item becomes `:lost`: no longer a sale, not paid out to the
  client, never back on the shop. Logged on the order's timeline.
  """

  alias Kirbs.Resources.{Item, Order, OrderEvent}

  def run(order_id, order_item_id) do
    with {:ok, order} <- Order.get(order_id, load: [order_items: :item]),
         :ok <- ensure_cancelled(order),
         {:ok, order_item} <- find_order_item(order, order_item_id),
         {:ok, item} <- Item.mark_lost(order_item.item),
         {:ok, _event} <- record_event(order, order_item) do
      {:ok, item}
    end
  end

  defp ensure_cancelled(%{status: :cancelled}), do: :ok

  defp ensure_cancelled(_order),
    do: {:error, "only an item of a cancelled order can be marked lost"}

  defp find_order_item(order, order_item_id) do
    case Enum.find(order.order_items, &(&1.id == order_item_id)) do
      nil -> {:error, "item is not in this order"}
      order_item -> {:ok, order_item}
    end
  end

  defp record_event(order, order_item) do
    OrderEvent.record(%{
      order_id: order.id,
      kind: :item_lost,
      source: :admin,
      summary: "Item lost: #{order_item.title}"
    })
  end
end
