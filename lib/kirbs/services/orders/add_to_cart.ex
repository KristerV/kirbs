defmodule Kirbs.Services.Orders.AddToCart do
  @moduledoc """
  Puts an item in the browser's cart (the pending order with this `cart_key`), reserving it for
  its own hour (items already in the cart keep theirs). First drops items that ran out but the
  expiry job has not swept yet (`PruneCart`), and opens a new cart when none is left. Adding an
  item that is already in the cart only returns the cart. Broadcasts the new cart
  (`Kirbs.Orders.CartUpdates`).
  """

  alias Kirbs.Resources.Order
  alias Kirbs.Orders.CartUpdates
  alias Kirbs.Services.Orders.PruneCart

  def run(cart_key, item_id, attrs \\ %{}) when is_binary(cart_key) do
    with {:ok, cart} <- open_cart(cart_key),
         {:ok, _order} <- add(cart, cart_key, item_id, attrs),
         {:ok, cart} <- Order.get_cart(cart_key) do
      CartUpdates.broadcast(cart_key, cart)
      {:ok, cart}
    end
  end

  defp open_cart(cart_key) do
    case Order.get_cart(cart_key, not_found_error?: false) do
      {:ok, nil} -> {:ok, nil}
      {:ok, cart} -> PruneCart.run(cart)
      error -> error
    end
  end

  # Another tab may open this browser's cart at the same moment (one pending cart per key):
  # then join that one instead of failing.
  defp add(nil, cart_key, item_id, attrs) do
    with {:error, error} <- Order.start([item_id], Map.put(attrs, :cart_key, cart_key)) do
      case Order.get_cart(cart_key, not_found_error?: false) do
        {:ok, %Order{} = cart} -> add(cart, cart_key, item_id, attrs)
        _ -> {:error, error}
      end
    end
  end

  defp add(cart, _cart_key, item_id, _attrs) do
    if Enum.any?(cart.order_items, &(&1.item_id == item_id)),
      do: {:ok, cart},
      else: Order.add_item(cart, item_id)
  end
end
