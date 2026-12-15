defmodule Kirbs.Resources.Order.Changes.ApplyRefundStatus do
  @moduledoc """
  `Order.refund` / `Order.note_refund_status`: derives `payment_status` from the Montonio refund
  status. No Montonio refund (manual payment) or SUCCESSFUL -> `:refunded` (stamps
  `refunded_at`); REJECTED / CANCELED -> `:refund_failed`; anything else -> `:refund_pending`.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    uuid = Ash.Changeset.get_attribute(changeset, :montonio_refund_uuid)
    status = Ash.Changeset.get_attribute(changeset, :refund_status)

    case payment_status(uuid, status) do
      :refunded ->
        changeset
        |> Ash.Changeset.force_change_attribute(:payment_status, :refunded)
        |> Ash.Changeset.force_change_attribute(:refunded_at, DateTime.utc_now())

      other ->
        Ash.Changeset.force_change_attribute(changeset, :payment_status, other)
    end
  end

  defp payment_status(nil, _status), do: :refunded
  defp payment_status(_uuid, "SUCCESSFUL"), do: :refunded
  defp payment_status(_uuid, status) when status in ["REJECTED", "CANCELED"], do: :refund_failed
  defp payment_status(_uuid, _status), do: :refund_pending
end
