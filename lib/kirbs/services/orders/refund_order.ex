defmodule Kirbs.Services.Orders.RefundOrder do
  @moduledoc """
  Admin cancels a paid order and refunds the buyer. For a Montonio payment it first asks Montonio
  to refund the amount paid; only when Montonio accepted the request is the order cancelled
  (`Order.refund`, payment status `:refund_pending` until the refund webhook says SUCCESSFUL) and
  the buyer emailed `message` as the reason. With `by_hand: true` (money already sent back outside
  Montonio, e.g. by bank transfer), or for an order without a Montonio payment, Montonio is not
  asked: the order is marked refunded and the buyer emailed. `email_buyer: false` skips the
  buyer email (staff already told the buyer themselves); `message` is then only the cancel reason.

  When Montonio refuses (e.g. the bank payment has not reached the settlement account yet, which
  takes about a business day) nothing changes: the refusal is logged on the order's timeline and
  returned, so the admin can try again later.
  """

  alias Kirbs.Montonio.Payments.CreateRefund
  alias Kirbs.Resources.{Order, OrderEvent}

  def run(order_id, message, opts \\ []) do
    with {:ok, message} <- validate_message(message),
         {:ok, order} <- Order.get(order_id),
         :ok <- ensure_refundable(order),
         {:ok, refund} <- request_refund(order, Keyword.get(opts, :by_hand, false)),
         {:ok, order} <-
           record_refund(order, refund, message, Keyword.get(opts, :email_buyer, true)) do
      {:ok, order}
    end
  end

  defp validate_message(message) when is_binary(message) do
    case String.trim(message) do
      "" -> {:error, "write the buyer a reason"}
      trimmed -> {:ok, trimmed}
    end
  end

  defp validate_message(_message), do: {:error, "write the buyer a reason"}

  defp ensure_refundable(%{status: :paid}), do: :ok
  defp ensure_refundable(%{payment_status: :refund_failed}), do: :ok

  defp ensure_refundable(_order),
    do: {:error, "only a paid, not yet shipped order can be refunded"}

  defp request_refund(_order, true), do: {:ok, nil}
  defp request_refund(%{montonio_order_uuid: nil}, _by_hand), do: {:ok, nil}

  defp request_refund(order, false) do
    params = %{
      order_uuid: order.montonio_order_uuid,
      amount_cents: order.amount_paid_cents || order.total_cents,
      idempotency_key: Ecto.UUID.generate()
    }

    case CreateRefund.run(params) do
      {:ok, refund} ->
        {:ok, refund}

      {:error, reason} ->
        log_refusal(order, reason)
        {:error, "Montonio did not accept the refund: " <> describe(reason)}
    end
  end

  defp record_refund(order, refund, message, email_buyer?) do
    attrs =
      case refund do
        nil ->
          %{cancel_reason: message, email_buyer: email_buyer?}

        r ->
          %{
            cancel_reason: message,
            email_buyer: email_buyer?,
            montonio_refund_uuid: r.refund_uuid,
            refund_status: r.status
          }
      end

    payload = if refund, do: refund.response, else: %{}
    Order.refund(order, attrs, context: %{event_source: :admin, event_payload: payload})
  end

  defp log_refusal(order, reason) do
    OrderEvent.record(%{
      order_id: order.id,
      kind: :error,
      source: :api,
      summary: "Montonio refused the refund: " <> describe(reason)
    })
  end

  defp describe({:http_error, status, %{"message" => message}}), do: "HTTP #{status}: #{message}"
  defp describe({:http_error, status, body}), do: "HTTP #{status}: #{inspect(body)}"
  defp describe(reason), do: inspect(reason)
end
