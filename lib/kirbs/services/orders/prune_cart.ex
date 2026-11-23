defmodule Kirbs.Services.Orders.PruneCart do
  @moduledoc """
  Drops the items of a cart (pending order) whose own hour ran out and releases them. When
  every item ran out the whole cart expires (`Order.expire`, kept as an abandoned order). An
  empty leftover cart (a removal whose delete failed) is deleted so it cannot block new adds.
  Returns the cart as it is now (nil when expired) and broadcasts it to the browser's tabs.
  """

  alias Kirbs.Orders.CartUpdates
  alias Kirbs.Resources.Order

  def run(%Order{status: :pending} = cart) do
    cart = Ash.load!(cart, :order_items)

    with {:ok, pruned} <- prune(cart, expired(cart)) do
      if cart.cart_key, do: CartUpdates.broadcast(cart.cart_key, pruned)
      {:ok, pruned}
    end
  end

  def run(%Order{} = order), do: {:ok, order}

  defp expired(cart) do
    now = DateTime.utc_now()

    Enum.filter(cart.order_items, fn oi ->
      DateTime.compare(oi.held_until || cart.reserved_until, now) != :gt
    end)
  end

  defp prune(%{order_items: []} = cart, _expired) do
    with :ok <- Ash.destroy(cart), do: {:ok, nil}
  end

  defp prune(cart, []), do: reload(cart)

  # A failure here means the expiry job or another tab pruned the same cart a moment ago:
  # either way the database now has the answer, so read it back.
  defp prune(cart, expired) when length(expired) == length(cart.order_items) do
    case Order.expire(cart) do
      {:ok, _} -> {:ok, nil}
      {:error, _} -> reload(cart)
    end
  end

  defp prune(cart, expired) do
    Enum.each(expired, &Order.remove_item(cart, &1.item_id))
    reload(cart)
  end

  defp reload(%{cart_key: nil} = cart),
    do: {:ok, Ash.load!(cart, [order_items: [item: [:images, :category]]], reuse_values?: false)}

  defp reload(cart) do
    case Order.get_cart(cart.cart_key, not_found_error?: false) do
      {:ok, %Order{order_items: []}} -> {:ok, nil}
      other -> other
    end
  end
end
