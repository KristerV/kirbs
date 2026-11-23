defmodule Kirbs.Services.Orders.ExpireReservations do
  @moduledoc """
  Drops run-out items from carts (`PruneCart`; a cart whose items all ran out expires), cancels
  submitted but unpaid orders whose payment hold ran out and releases their items, then sweeps
  any orphaned expired item reservations (reserved items without a live order).
  """

  require Logger

  alias Kirbs.Resources.{Item, Order}
  alias Kirbs.Services.Orders.PruneCart

  def run do
    with {:ok, orders} <- Order.list_expired(),
         {:ok, cancelled} <- cancel_all(orders),
         {:ok, items} <- Item.list_expired_reservations(),
         {:ok, released} <- release_all(items) do
      {:ok, %{orders_cancelled: cancelled, items_released: released}}
    end
  end

  defp cancel_all(orders) do
    Enum.reduce_while(orders, {:ok, 0}, fn order, {:ok, count} ->
      case expire(order) do
        {:ok, _} ->
          {:cont, {:ok, count + 1}}

        # e.g. paid a moment ago: skip it, don't block the rest of the sweep
        {:error, error} ->
          Logger.warning("Could not expire order #{order.reference}: #{inspect(error)}")
          {:cont, {:ok, count}}
      end
    end)
  end

  defp expire(%Order{status: :pending} = cart), do: PruneCart.run(cart)
  defp expire(order), do: Order.expire(order)

  defp release_all(items) do
    Enum.reduce_while(items, {:ok, 0}, fn item, {:ok, count} ->
      case Item.release_reservation(item, item.reserved_until) do
        {:ok, _} -> {:cont, {:ok, count + 1}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end
end
