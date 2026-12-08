defmodule Kirbs.Notifications.Categories do
  @moduledoc """
  The kinds of notification the app sends, their labels, and the per-category on/off switch
  (a `Settings` row `notifications_paused:<category>` = "true").
  """

  alias Kirbs.Resources.Settings

  @categories [:order_paid, :order_shipped, :staff_new_order, :password_reset, :account_confirm]

  @labels %{
    order_paid: "Order paid (buyer)",
    order_shipped: "Order shipped (buyer)",
    staff_new_order: "New order (staff)",
    password_reset: "Password reset",
    account_confirm: "Account confirmation"
  }

  def all, do: @categories

  def label(category), do: Map.get(@labels, category, to_string(category))

  def paused?(category) do
    case Settings.get_by_key(key(category), not_found_error?: false) do
      {:ok, %{value: "true"}} -> true
      _ -> false
    end
  end

  def set_paused(category, paused?) when category in @categories do
    Settings.create(%{key: key(category), value: to_string(paused?)})
  end

  defp key(category), do: "notifications_paused:#{category}"
end
