defmodule Kirbs.Orders.Emails do
  @moduledoc """
  Builds the transactional order emails (Swoosh, Estonian): `paid`, `shipped` and `refunded` to
  the buyer, `new_order` and `refund_failed` to staff. Queued and logged as `Notification`s by `Order.Changes.EnqueueEmail`.

  Sender: `config :kirbs, :shop_mail, from: {"Kirbs", "no-reply@kirbs.ee"}` (set from
  `MAIL_FROM` / `MAILGUN_DOMAIN` in runtime.exs). Staff recipient: `:shop_mail, :staff_to`.
  """
  import Swoosh.Email

  alias Kirbs.Shipping.Rates
  alias KirbsWeb.Shop.Labels

  def build(:paid, order),
    do: base(buyer(order), "Kirbs: tellimus #{order.reference} on tasutud", paid_text(order))

  def build(:shipped, order),
    do: base(buyer(order), "Kirbs: tellimus #{order.reference} on teel", shipped_text(order))

  def build(:refunded, order),
    do:
      base(buyer(order), "Kirbs: tellimus #{order.reference} on tühistatud", refunded_text(order))
      |> reply_to(setting(:staff_to, {"Mara", "mara.viirsaar@gmail.com"}))

  def build(:refund_failed, order) do
    subject = "Tagastus ebaõnnestus: #{order.reference} – #{Labels.cents(order.refunded_cents)}"

    base(
      setting(:staff_to, {"Mara", "mara.viirsaar@gmail.com"}),
      subject,
      refund_failed_text(order)
    )
  end

  def build(:new_order, order) do
    subject = "Uus tellimus #{order.reference} – #{Labels.cents(order.total_cents)}"

    base(setting(:staff_to, {"Mara", "mara.viirsaar@gmail.com"}), subject, new_order_text(order))
    |> reply_to({order.buyer_name, order.buyer_email})
  end

  defp buyer(order), do: {order.buyer_name, order.buyer_email}

  defp base(recipient, subject, text) do
    new()
    |> to(recipient)
    |> from(setting(:from, {"Kirbs", "no-reply@kirbs.ee"}))
    |> subject(subject)
    |> text_body(text)
    |> html_body(html(text))
  end

  defp setting(key, default) do
    :kirbs
    |> Application.get_env(:shop_mail, [])
    |> Keyword.get(key, default)
  end

  defp new_order_text(order) do
    """
    Uus tasutud tellimus #{order.reference}!

    #{items_block(order)}
    #{delivery_line(order)}
    Kokku: #{Labels.cents(order.total_cents)}

    Ostja: #{order.buyer_name}, #{order.buyer_email}, #{order.buyer_phone}

    Tellimus: #{admin_order_url(order)}
    """
  end

  defp paid_text(order) do
    """
    Tere, #{order.buyer_name}!

    Saime makse kätte, aitäh! Tellimus #{order.reference} on tasutud.

    #{items_block(order)}
    #{delivery_line(order)}

    #{next_step(order)}
    Tellimuse seis: #{order_url(order)}

    Kirbs
    """
  end

  defp refunded_text(order) do
    """
    Tere, #{order.buyer_name}!

    Kahjuks pidime tellimuse #{order.reference} tühistama.

    #{order.cancel_reason}

    #{items_block(order)}

    Tagastame #{Labels.cents(order.refunded_cents)} samale kontole, millelt makse tehti. Raha jõuab tavaliselt kohale mõne tööpäeva jooksul. Kui sul on küsimusi, vasta sellele kirjale.

    Vabandame ebamugavuste pärast!

    Kirbs
    """
  end

  defp refund_failed_text(order) do
    """
    Montonio lükkas tellimuse #{order.reference} tagastuse tagasi: #{order.refund_status}#{reason(order.refund_failure_reason)}.

    Ostja (#{order.buyer_name}, #{order.buyer_email}) ootab #{Labels.cents(order.refunded_cents)} tagasi.
    Proovi tellimuse lehel uuesti või tagasta raha käsitsi Montonio partnerisüsteemis.

    Tellimus: #{admin_order_url(order)}
    """
  end

  defp reason(nil), do: ""
  defp reason(text), do: " (#{text})"

  defp shipped_text(order) do
    tracking =
      case {order.tracking_number, order.tracking_url} do
        {nil, _} -> ""
        {number, nil} -> "Jälgimisnumber: #{number}\n"
        {number, url} -> "Jälgimisnumber: #{number}\nJälgi saadetist: #{url}\n"
      end

    """
    Tere, #{order.buyer_name}!

    Tellimus #{order.reference} on teele pandud.

    #{delivery_line(order)}
    #{tracking}
    Tellimuse seis: #{order_url(order)}

    Kirbs
    """
  end

  defp next_step(_order), do: "Paneme saadetise peagi teele ja anname siis uuesti teada."

  defp items_block(order) do
    lines = Enum.map(order.order_items, &"- #{&1.title}: #{Labels.cents(&1.price_cents)}")
    Enum.join(["Tellitud:" | lines], "\n")
  end

  defp delivery_line(order),
    do:
      "Tarne: #{Rates.label(order.delivery_method)} – #{order.pickup_point_name}, #{shipping(order)}"

  defp shipping(%{shipping_cents: 0}), do: "tasuta"
  defp shipping(order), do: Labels.cents(order.shipping_cents)

  defp order_url(order), do: KirbsWeb.Endpoint.url() <> "/order/#{order.token}"

  @doc "Admin page of the order."
  def admin_order_url(order), do: KirbsWeb.Endpoint.url() <> "/orders/#{order.id}"

  defp html(text) do
    escaped = text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

    ~s(<div style="font-family:system-ui,sans-serif;font-size:15px;line-height:1.6;color:#44403c;white-space:pre-wrap">#{escaped}</div>)
  end
end
