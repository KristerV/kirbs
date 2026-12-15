defmodule Kirbs.Montonio.Payments.VerifyRefundToken do
  @moduledoc """
  Verifies the `refundToken` Montonio posts to the order's notification URL when a refund changes
  status. Claims: `refundUuid`, `refundStatus` (PENDING | PROCESSING | SUCCESSFUL | REJECTED |
  CANCELED), `refundStatusDescription`, `refundAmount`, `orderUuid`, `accessKey`.
  """

  alias Kirbs.Montonio.{Config, Jwt}

  def run(token) do
    with :ok <- ensure_configured(),
         {:ok, claims} <- Jwt.verify(token),
         :ok <- check_access_key(claims),
         {:ok, update} <- extract(claims) do
      {:ok, update}
    end
  end

  defp ensure_configured do
    if Config.configured?(), do: :ok, else: {:error, :montonio_not_configured}
  end

  defp check_access_key(%{"accessKey" => key}) do
    if key == Config.access_key(), do: :ok, else: {:error, :access_key_mismatch}
  end

  defp check_access_key(_claims), do: {:error, :access_key_mismatch}

  defp extract(%{"refundUuid" => uuid, "refundStatus" => status, "orderUuid" => order_uuid} = c)
       when is_binary(uuid) and is_binary(status) and is_binary(order_uuid) do
    {:ok,
     %{
       claims: c,
       refund_uuid: uuid,
       refund_status: status,
       description: c["refundStatusDescription"],
       amount: c["refundAmount"],
       order_uuid: order_uuid
     }}
  end

  defp extract(_claims), do: {:error, :missing_claims}
end
