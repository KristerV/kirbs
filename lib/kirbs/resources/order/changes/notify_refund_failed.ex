defmodule Kirbs.Resources.Order.Changes.NotifyRefundFailed do
  @moduledoc """
  `Order.note_refund_status`: when Montonio rejected or cancelled the refund, emails the staff
  (once per Montonio refund) so the buyer is not left without their money.
  """
  use Ash.Resource.Change

  alias Kirbs.Orders.Emails
  alias Kirbs.Services.Notifications.EnqueueEmail

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, order ->
      if order.payment_status == :refund_failed, do: notify(order), else: {:ok, order}
    end)
  end

  defp notify(order) do
    with {:ok, loaded} <- Ash.load(order, :order_items),
         {:ok, _notification} <-
           EnqueueEmail.run(Emails.build(:refund_failed, loaded), :staff_refund_failed,
             dedupe_key: "staff_refund_failed:#{order.montonio_refund_uuid}",
             order_id: order.id
           ) do
      {:ok, order}
    end
  end
end
