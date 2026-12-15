defmodule Kirbs.Resources.Order.Changes.EnqueueEmail do
  @moduledoc """
  Queues a transactional order email as a `Notification` in the action's transaction (built now,
  so the log shows exactly what went out). One per order and kind: `dedupe_key` is
  `<category>:<order id>`.

  Options: `kind` (:paid | :shipped | :refunded | :new_order).
  """
  use Ash.Resource.Change

  alias Kirbs.Orders.Emails
  alias Kirbs.Services.Notifications.EnqueueEmail

  @categories %{
    paid: :order_paid,
    shipped: :order_shipped,
    refunded: :order_refunded,
    new_order: :staff_new_order
  }

  @impl true
  def change(changeset, opts, _context) do
    kind = Keyword.fetch!(opts, :kind)
    category = Map.fetch!(@categories, kind)

    Ash.Changeset.after_action(changeset, fn _changeset, order ->
      with {:ok, loaded} <- Ash.load(order, :order_items),
           {:ok, _notification} <-
             EnqueueEmail.run(Emails.build(kind, loaded), category,
               dedupe_key: "#{category}:#{order.id}",
               order_id: order.id
             ) do
        {:ok, order}
      end
    end)
  end
end
