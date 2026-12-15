defmodule Kirbs.Resources.Order.Changes.SetRefundedAmount do
  @moduledoc "`Order.refund`: records the whole amount paid (or the order total) as refunded."
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    amount = changeset.data.amount_paid_cents || changeset.data.total_cents
    Ash.Changeset.force_change_attribute(changeset, :refunded_cents, amount)
  end
end
