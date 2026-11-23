defmodule Kirbs.Orders.CartUpdates do
  @moduledoc """
  PubSub for a browser's cart, so the header badge, the cart page and the checkout update in
  every open tab. Messages are `{:cart_updated, cart | nil}`.
  """

  def subscribe(cart_key), do: Phoenix.PubSub.subscribe(Kirbs.PubSub, topic(cart_key))

  def broadcast(cart_key, cart),
    do: Phoenix.PubSub.broadcast(Kirbs.PubSub, topic(cart_key), {:cart_updated, cart})

  defp topic(cart_key), do: "cart:" <> cart_key
end
