defmodule Kirbs.Montonio.RefundFlowTest do
  @moduledoc "Admin refund of a paid Montonio order and the refund webhook (Req.Test stubs)."
  use KirbsWeb.ConnCase, async: false

  import Kirbs.MontonioHelpers
  import Kirbs.ShopFixtures
  import Phoenix.LiveViewTest

  alias Kirbs.Montonio.Jwt
  alias Kirbs.Resources.{Item, Notification, Order, OrderEvent}

  setup {Req.Test, :set_req_test_from_context}

  setup do
    reset_store()
    seed_shop!()
    :ok
  end

  defp admin_conn(conn) do
    user =
      Ash.create!(
        Kirbs.Accounts.User,
        %{
          email: "admin#{System.unique_integer([:positive])}@example.com",
          password: "supersecret123",
          password_confirmation: "supersecret123"
        },
        action: :register_with_password,
        authorize?: false
      )

    conn
    |> Phoenix.ConnTest.init_test_session(%{})
    |> AshAuthentication.Plug.Helpers.store_in_session(user)
  end

  defp paid_order(conn) do
    item = item!(bag!(), %{listed_price: 30})
    {:ok, order} = Order.start([item.id])

    {:ok, order} =
      Order.submit(order, %{
        buyer_name: "Mari Maasikas",
        buyer_email: "mari@example.com",
        buyer_phone: "+372 5551234",
        delivery_method: :omniva_parcel_machine,
        pickup_point_id: "omniva-tallinn-ulemiste"
      })

    {:ok, order} =
      Order.set_montonio_ref(order, %{
        montonio_order_ref: "mont-#{order.reference}",
        montonio_payment_url: "https://pay.example"
      })

    token = order_token(%{"merchantReference" => order.reference, "grandTotal" => 21.99})
    assert conn |> post("/webhooks/montonio", %{"orderToken" => token}) |> response(200)

    {Order.get!(order.id), item}
  end

  defp stub_refund(test_pid, response) do
    Req.Test.stub(Kirbs.Montonio, fn conn ->
      {:ok, raw, conn} = Plug.Conn.read_body(conn)
      %{"data" => jwt} = Jason.decode!(raw)
      send(test_pid, {:refund_request, conn.request_path, decode_unverified(jwt)})

      case response do
        {:ok, status} ->
          Req.Test.json(conn, %{"uuid" => "refund-1", "status" => status, "amount" => 21.99})

        {:error, http_status, body} ->
          conn |> Plug.Conn.put_status(http_status) |> Req.Test.json(body)
      end
    end)
  end

  defp refund_via_page(order, message \\ "Toode on kahjuks otsas.") do
    {:ok, view, _} = live(admin_conn(build_conn()), ~p"/orders/#{order.id}")
    view |> element("#open-refund") |> render_click()
    view |> form("#refund-form", refund: %{message: message}) |> render_submit()
    view
  end

  defp refund_webhook(conn, order, status, description \\ nil) do
    token =
      Jwt.sign(
        %{
          "accessKey" => Kirbs.Montonio.Config.access_key(),
          "refundUuid" => "refund-1",
          "refundStatus" => status,
          "refundStatusDescription" => description,
          "refundAmount" => 21.99,
          "orderUuid" => order.montonio_order_uuid
        },
        600
      )

    post(conn, "/webhooks/montonio", %{"refundToken" => token})
  end

  defp categories(order), do: Enum.map(Notification.list_for_order!(order.id), & &1.category)

  test "refund asks Montonio, cancels the order and emails the buyer", %{conn: conn} do
    {order, item} = paid_order(conn)
    stub_refund(self(), {:ok, "PENDING"})

    view = refund_via_page(order)

    assert_received {:refund_request, "/api/refunds", claims}
    assert claims["orderUuid"] == order.montonio_order_uuid
    assert claims["amount"] == 21.99
    assert is_binary(claims["idempotencyKey"])

    refunded = Order.get!(order.id)
    assert refunded.status == :cancelled
    assert refunded.payment_status == :refund_pending
    assert refunded.montonio_refund_uuid == "refund-1"
    assert refunded.refunded_cents == 2199
    assert refunded.cancel_reason == "Toode on kahjuks otsas."
    assert :order_refunded in categories(order)
    assert Ash.get!(Item, item.id).status == :sold
    assert has_element?(view, "#refund-status", "PENDING")
    refute has_element?(view, "#refund-modal")
    refute has_element?(view, "#open-refund")
  end

  test "a refund Montonio refuses changes nothing and is logged", %{conn: conn} do
    {order, _} = paid_order(conn)
    stub_refund(self(), {:error, 400, %{"message" => "insufficient funds"}})

    view = refund_via_page(order)

    assert render(view) =~ "insufficient funds"
    unchanged = Order.get!(order.id)
    assert unchanged.status == :paid
    assert unchanged.payment_status == :paid
    refute :order_refunded in categories(order)
    assert Enum.any?(OrderEvent.list_for_order!(order.id), &(&1.kind == :error))
  end

  test "a refund needs a message for the buyer", %{conn: conn} do
    {order, _} = paid_order(conn)
    stub_refund(self(), {:ok, "PENDING"})

    refund_via_page(order, "  ")

    refute_received {:refund_request, _, _}
    assert Order.get!(order.id).status == :paid
  end

  test "webhook SUCCESSFUL marks it refunded, replays are ignored", %{conn: conn} do
    {order, _} = paid_order(conn)
    stub_refund(self(), {:ok, "PENDING"})
    refund_via_page(order)
    order = Order.get!(order.id)

    assert conn |> refund_webhook(order, "SUCCESSFUL") |> response(200)
    assert build_conn() |> refund_webhook(order, "SUCCESSFUL") |> response(200)

    refunded = Order.get!(order.id)
    assert refunded.payment_status == :refunded
    assert refunded.refunded_at
    assert Enum.count(OrderEvent.list_for_order!(order.id), &(&1.kind == :refund_webhook)) == 1
  end

  test "webhook REJECTED tells the staff and the refund can be retried", %{conn: conn} do
    {order, _} = paid_order(conn)
    stub_refund(self(), {:ok, "PENDING"})
    refund_via_page(order)
    order = Order.get!(order.id)

    assert conn |> refund_webhook(order, "REJECTED", "INSUFFICIENT_FUNDS") |> response(200)

    failed = Order.get!(order.id)
    assert failed.payment_status == :refund_failed
    assert failed.refund_failure_reason == "INSUFFICIENT_FUNDS"
    assert :staff_refund_failed in categories(order)

    {:ok, view, _} = live(admin_conn(build_conn()), ~p"/orders/#{order.id}")
    refute has_element?(view, "#mark-paid")
    view |> element("#open-refund") |> render_click()
    view |> form("#refund-form", refund: %{message: "Proovime uuesti."}) |> render_submit()

    assert_received {:refund_request, "/api/refunds", _}
    assert_received {:refund_request, "/api/refunds", _}
    retried = Order.get!(order.id)
    assert retried.payment_status == :refund_pending
    assert retried.refund_failure_reason == nil
    assert Enum.count(categories(order), &(&1 == :order_refunded)) == 1
  end

  test "refunded by hand skips Montonio, marks it refunded and emails the buyer", %{conn: conn} do
    {order, _} = paid_order(conn)
    stub_refund(self(), {:ok, "PENDING"})

    {:ok, view, _} = live(admin_conn(build_conn()), ~p"/orders/#{order.id}")
    view |> element("#open-refund") |> render_click()

    view
    |> form("#refund-form", refund: %{message: "Toode on otsas.", by_hand: "true"})
    |> render_submit()

    refute_received {:refund_request, _, _}
    refunded = Order.get!(order.id)
    assert refunded.status == :cancelled
    assert refunded.payment_status == :refunded
    assert refunded.montonio_refund_uuid == nil
    assert refunded.refunded_at
    assert :order_refunded in categories(order)
  end

  test "refunded by hand without emailing the buyer sends no refund email", %{conn: conn} do
    {order, _} = paid_order(conn)
    stub_refund(self(), {:ok, "PENDING"})

    {:ok, view, _} = live(admin_conn(build_conn()), ~p"/orders/#{order.id}")
    view |> element("#open-refund") |> render_click()
    assert has_element?(view, "#refund-modal")

    view
    |> form("#refund-form",
      refund: %{message: "Toode on otsas.", by_hand: "true", email_buyer: "false"}
    )
    |> render_submit()

    refute_received {:refund_request, _, _}
    refunded = Order.get!(order.id)
    assert refunded.payment_status == :refunded
    refute :order_refunded in categories(order)
    refute has_element?(view, "#refund-modal")
  end

  test "a refunded order is never marked paid again", %{conn: conn} do
    {order, _} = paid_order(conn)
    stub_refund(self(), {:ok, "PENDING"})
    refund_via_page(order)

    assert {:error, _} = Order.mark_paid(Order.get!(order.id), %{})
  end
end
