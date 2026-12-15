defmodule Kirbs.Repo.Migrations.ReopenK7218014ForRefund do
  @moduledoc """
  One-off data fix. K7218014 was marked "refunded" on 2026-12-09 back when that button only did
  the bookkeeping: Montonio never refunded the buyer and no email went out. Puts it back to paid
  so the new "Cancel and refund" form can refund it through Montonio and email the buyer.
  Only touches the order while it is still in exactly that state; a no-op elsewhere (dev, test).
  """
  use Ecto.Migration

  def up do
    execute("""
    INSERT INTO order_events (order_id, kind, source, summary)
    SELECT id, 'manual_note', 'admin',
           'Refund bookkeeping of 09.12 undone (it never reached Montonio); back to paid to refund through Montonio'
    FROM orders
    WHERE reference = 'K7218014' AND status = 'cancelled' AND payment_status = 'refunded'
      AND montonio_refund_uuid IS NULL
    """)

    execute("""
    UPDATE orders
    SET status = 'paid', payment_status = 'paid', cancelled_at = NULL, cancel_reason = NULL,
        refunded_cents = NULL, refunded_at = NULL, updated_at = now() AT TIME ZONE 'utc'
    WHERE reference = 'K7218014' AND status = 'cancelled' AND payment_status = 'refunded'
      AND montonio_refund_uuid IS NULL
    """)
  end

  def down, do: :ok
end
