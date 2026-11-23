defmodule Kirbs.Services.Orders.RemoveFromCart do
  @moduledoc """
  Takes an item out of the browser's cart and releases it. A cart left empty is deleted so it
  never shows up as an abandoned order. Broadcasts the new cart (nil when deleted).
  """

  alias Kirbs.Resources.Order
  alias Kirbs.Orders.CartUpdates

  def run(cart_key, item_id) when is_binary(cart_key) do
    with {:ok, cart} <- Order.get_cart(cart_key),
         {:ok, cart} <- Order.remove_item(cart, item_id),
         {:ok, cart} <- drop_if_empty(cart, cart_key) do
      CartUpdates.broadcast(cart_key, cart)
      {:ok, cart}
    end
  end

  defp drop_if_empty(cart, cart_key) do
    case Order.get_cart(cart_key) do
      {:ok, %{order_items: []}} -> with :ok <- Ash.destroy(cart), do: {:ok, nil}
      other -> other
    end
  end
end
