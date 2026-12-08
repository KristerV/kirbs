defmodule Kirbs.Services.Orders.NotifyDiscord do
  @moduledoc """
  Posts a short "new order" message for a paid order to a Discord webhook.

  Webhook: `config :kirbs, :discord, webhook_url: "..."` (`DISCORD_WEBHOOK_URL` in runtime.exs).
  Without a webhook it does nothing (`{:ok, :disabled}`).
  """

  alias Kirbs.Orders.Emails
  alias Kirbs.Resources.Order
  alias Kirbs.Shipping.Rates
  alias KirbsWeb.Shop.Labels

  def run(order_id) do
    with {:ok, url} <- webhook_url(),
         {:ok, order} <- Order.get(order_id),
         {:ok, result} <- post(url, message(order)) do
      {:ok, result}
    end
  end

  defp webhook_url do
    case :kirbs |> Application.get_env(:discord, []) |> Keyword.get(:webhook_url) do
      url when is_binary(url) and url != "" -> {:ok, url}
      _ -> {:ok, :disabled}
    end
  end

  defp post(:disabled, _content), do: {:ok, :disabled}

  defp post(url, content) do
    req_options = Application.get_env(:kirbs, :discord_req_options, [])

    case Req.post(url, [json: %{content: content}] ++ req_options) do
      {:ok, %Req.Response{status: status}} when status in 200..299 -> {:ok, :sent}
      {:ok, %Req.Response{status: status, body: body}} -> {:error, {:discord, status, body}}
      {:error, error} -> {:error, error}
    end
  end

  defp message(order) do
    items =
      Enum.map_join(order.order_items, "\n", &"• #{&1.title} – #{Labels.cents(&1.price_cents)}")

    """
    🛒 **Uus tellimus #{order.reference}** – #{Labels.cents(order.total_cents)}
    #{items}
    #{order.buyer_name} · #{Rates.label(order.delivery_method)}
    #{Emails.admin_order_url(order)}
    """
  end
end
