defmodule KirbsWeb.LiveCart do
  @moduledoc """
  on_mount hook for the public pages: assigns `@cart_key` (from the session) and `@cart`, the
  browser's open cart with its items, or nil when there is none or it is empty. Every item has
  its own hour; `reserved_until` is the oldest item's deadline (the header countdown).
  Connected, it follows the cart live: `Kirbs.Orders.CartUpdates` broadcasts from other tabs,
  and a timer that drops the oldest item (`PruneCart`) when its hour is up. Push changes with
  `put_cart/2`.
  """
  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [attach_hook: 4, connected?: 1]

  alias Kirbs.Orders.CartUpdates
  alias Kirbs.Resources.Order
  alias Kirbs.Services.Orders.PruneCart

  def on_mount(:default, _params, session, socket) do
    key = session[KirbsWeb.Plugs.CartKey.session_key()]

    if key && connected?(socket), do: CartUpdates.subscribe(key)

    {:cont,
     socket
     |> assign(:cart_key, key)
     |> put_cart(load(key))
     |> attach_hook(:cart, :handle_info, &handle_info/2)}
  end

  @doc "Assigns the cart (nil when empty) and schedules the oldest item's expiry."
  def put_cart(socket, cart) do
    cart = if open?(cart), do: cart

    if cart && connected?(socket) do
      ms = DateTime.diff(cart.reserved_until, DateTime.utc_now(), :millisecond)
      Process.send_after(self(), {:cart_expired, cart.reserved_until}, max(ms, 0) + 500)
    end

    assign(socket, :cart, cart)
  end

  @doc "Reloads the cart from the database (e.g. after checkout submitted it)."
  def reload(socket), do: put_cart(socket, load(socket.assigns.cart_key))

  defp handle_info({:cart_updated, cart}, socket), do: {:halt, put_cart(socket, cart)}

  # Stale timers (the oldest item was removed meanwhile) are ignored.
  defp handle_info({:cart_expired, deadline}, socket) do
    case socket.assigns.cart do
      %{reserved_until: ^deadline} = cart -> {:halt, put_cart(socket, prune(cart))}
      _ -> {:halt, socket}
    end
  end

  defp handle_info(_message, socket), do: {:cont, socket}

  defp load(nil), do: nil

  defp load(key) do
    case Order.get_cart(key, not_found_error?: false) do
      {:ok, %Order{} = cart} -> if expired?(cart), do: prune(cart), else: cart
      _ -> nil
    end
  end

  defp prune(cart) do
    case PruneCart.run(cart) do
      {:ok, cart} -> cart
      _ -> nil
    end
  end

  defp expired?(cart), do: DateTime.compare(cart.reserved_until, DateTime.utc_now()) != :gt

  defp open?(%Order{order_items: [_ | _]} = cart), do: not expired?(cart)
  defp open?(_cart), do: false
end
