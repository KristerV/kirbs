defmodule Kirbs.Montonio.Payments.CreateRefund do
  @moduledoc """
  Asks Montonio to refund a paid Stargate order (`POST /refunds`, JWT in the body). The money goes
  back to the original payer. Montonio answers with a `PENDING` refund and reports the outcome
  later with a `refundToken` webhook (`Kirbs.Montonio.Payments.ApplyRefundUpdate`).

  Params: `%{order_uuid: "...", amount_cents: 2199, idempotency_key: "..."}`.

  Montonio refuses (HTTP 400) a refund above what is still refundable, so a repeated request can
  never pay out twice. Bank payments are refundable only once the money has reached the
  settlement account (usually the next business day).
  """

  alias Kirbs.Montonio.{Client, Config, Jwt}

  @token_ttl 600

  def run(%{order_uuid: uuid, amount_cents: cents, idempotency_key: key})
      when is_binary(uuid) and is_integer(cents) and cents > 0 and is_binary(key) do
    with :ok <- ensure_configured(),
         token = Jwt.sign(payload(uuid, cents, key), @token_ttl),
         {:ok, body} <- post(token),
         {:ok, refund} <- parse(body) do
      {:ok, refund}
    end
  end

  def run(_params), do: {:error, :invalid_refund_params}

  defp ensure_configured do
    if Config.configured?(), do: :ok, else: {:error, :montonio_not_configured}
  end

  defp payload(uuid, cents, key) do
    %{
      "accessKey" => Config.access_key(),
      "orderUuid" => uuid,
      "amount" => Float.round(cents / 100, 2),
      "idempotencyKey" => key
    }
  end

  defp post(token) do
    Client.stargate() |> Req.post(url: "/refunds", json: %{data: token}) |> Client.handle()
  end

  defp parse(%{"uuid" => uuid, "status" => status} = body)
       when is_binary(uuid) and is_binary(status),
       do: {:ok, %{refund_uuid: uuid, status: status, response: body}}

  defp parse(body), do: {:error, {:unexpected_response, body}}
end
