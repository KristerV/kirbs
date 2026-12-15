defmodule Kirbs.Montonio.Payments.ApplyRefundUpdate do
  @moduledoc """
  Handles a Montonio refund webhook (`{"refundToken": jwt}` on the order's notification URL):
  verifies the token, finds the order by its Montonio order uuid and stores the refund's new
  status (`Order.note_refund_status`). A refund kirbs did not start (e.g. made in the partner
  system) is only noted on the timeline. Replays are recognised by the event's external id
  `<refundUuid>:<refundStatus>` and ignored.
  """

  require Logger

  alias Kirbs.Montonio.Payments.VerifyRefundToken
  alias Kirbs.Montonio.RedactPayload
  alias Kirbs.Resources.{Order, OrderEvent}

  def run(token) do
    with {:ok, update} <- VerifyRefundToken.run(token),
         {:ok, outcome} <- apply_update(update) do
      {:ok, Map.put(update, :outcome, outcome)}
    end
  end

  defp apply_update(update) do
    external_id = "#{update.refund_uuid}:#{update.refund_status}"

    with {:ok, order} <- find_order(update),
         {:ok, nil} <-
           OrderEvent.get_by_external(:refund_webhook, external_id, not_found_error?: false),
         {:ok, outcome} <- store(order, update, external_id) do
      {:ok, outcome}
    else
      {:ok, %OrderEvent{}} -> {:ok, :duplicate}
      {:unknown, _} -> {:ok, :unknown_order}
      {:error, reason} -> {:error, {:handler_failed, reason}}
    end
  end

  defp find_order(%{order_uuid: uuid} = update) do
    case Order.get_by_montonio_order_uuid(uuid, not_found_error?: false) do
      {:ok, nil} ->
        Logger.warning(
          "Montonio refund update for unknown order #{uuid} (#{update.refund_status})"
        )

        {:unknown, uuid}

      other ->
        other
    end
  end

  defp store(%{montonio_refund_uuid: uuid} = order, update, external_id)
       when uuid == update.refund_uuid do
    attrs = %{refund_status: update.refund_status, refund_failure_reason: update.description}

    ctx = %{
      event_source: :montonio_webhook,
      event_payload: update.claims,
      event_external_id: external_id
    }

    case Order.note_refund_status(order, attrs, context: ctx) do
      {:ok, _order} -> {:ok, :handled}
      {:error, error} -> {:error, error}
    end
  end

  defp store(order, update, external_id) do
    attrs = %{
      order_id: order.id,
      kind: :refund_webhook,
      source: :montonio_webhook,
      external_id: external_id,
      summary:
        "Montonio refund #{update.refund_uuid} #{update.refund_status} (not started from kirbs)",
      payload: RedactPayload.run(update.claims)
    }

    case OrderEvent.record(attrs) do
      {:ok, _event} -> {:ok, :noted}
      {:error, error} -> {:error, error}
    end
  end
end
