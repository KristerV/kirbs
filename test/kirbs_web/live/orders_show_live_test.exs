defmodule KirbsWeb.OrdersShowLiveTest do
  use KirbsWeb.ConnCase
  use Oban.Testing, repo: Kirbs.Repo

  import Phoenix.LiveViewTest
  import Kirbs.ShopFixtures

  alias Kirbs.Accounting
  alias Kirbs.Resources.{Item, Order, OrderEvent}

  setup do
    seed_shop!()
    item = item!(bag!(), %{listed_price: 20})
    {:ok, order} = Order.start([item.id])

    {:ok, order} =
      Order.submit(order, %{
        buyer_name: "Mari Maasikas",
        buyer_email: "mari@example.com",
        buyer_phone: "5551234",
        delivery_method: :dpd_parcel_machine,
        pickup_point_id: "dpd-tartu-tasku"
      })

    %{order: order, item: item}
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

  test "requires login", %{conn: conn, order: order} do
    assert {:error, {:redirect, %{to: "/login"}}} = live(conn, ~p"/orders/#{order.id}")
  end

  test "list rows link to the detail page", %{conn: conn, order: order} do
    {:ok, view, _} = live(admin_conn(conn), ~p"/orders")
    view |> element("#order-link-#{order.id}") |> render_click()
    assert_redirect(view, ~p"/orders/#{order.id}")
  end

  test "shows facts and timeline, and adds a note", %{conn: conn, order: order} do
    {:ok, view, _} = live(admin_conn(conn), ~p"/orders/#{order.id}")

    assert has_element?(view, "#order-reference", order.reference)
    assert has_element?(view, "#order-buyer", "mari@example.com")
    assert has_element?(view, "#order-delivery")
    assert has_element?(view, "#order-payment")
    assert has_element?(view, "#order-shipment")
    assert has_element?(view, "#order-timeline [data-kind=status_changed]")

    view |> form("#note-form", note: %{summary: "Buyer called"}) |> render_submit()

    assert has_element?(view, "#order-timeline [data-kind=manual_note]", "Buyer called")

    assert [%{kind: :status_changed}, %{kind: :manual_note, source: :admin}] =
             OrderEvent.list_for_order!(order.id)
  end

  test "shows items with bag and next step", %{conn: conn, order: order, item: item} do
    {:ok, view, _} = live(admin_conn(conn), ~p"/orders/#{order.id}")

    [oi] = Order.get!(order.id).order_items
    assert has_element?(view, "#order-item-#{oi.id}", oi.title)
    assert has_element?(view, "#bag-#{oi.id}", "bag #")
    assert has_element?(view, "#next-step[data-step=payment]")
    refute has_element?(view, "#pack-#{oi.id}")
    assert item.id == oi.item_id
  end

  test "mark paid, then pack items with the checklist", %{conn: conn, order: order} do
    {:ok, view, _} = live(admin_conn(conn), ~p"/orders/#{order.id}")
    view |> element("#mark-paid") |> render_click()

    assert has_element?(view, "#order-status", "paid")
    assert has_element?(view, "#next-step[data-step=pack]")

    [oi] = Order.get!(order.id).order_items
    view |> element("#pack-#{oi.id}") |> render_click()

    assert has_element?(view, "#order-item-#{oi.id}[data-packed=true]")
    assert has_element?(view, "#packed-count", "1/1")
    refute has_element?(view, "#next-step[data-step=pack]")
    assert has_element?(view, "#order-timeline [data-kind=packing]")
    assert Ash.get!(Kirbs.Resources.OrderItem, oi.id).packed_at

    view |> element("#pack-#{oi.id}") |> render_click()
    assert has_element?(view, "#order-item-#{oi.id}[data-packed=false]")
    assert has_element?(view, "#next-step[data-step=pack]")
  end

  test "mark shipped by hand with a tracking number", %{conn: conn, order: order} do
    {:ok, _} = Order.mark_paid(order)
    {:ok, view, _} = live(admin_conn(conn), ~p"/orders/#{order.id}")

    view |> form("#mark-shipped-form", ship: %{tracking_number: "CC9EE"}) |> render_submit()

    assert has_element?(view, "#order-status", "shipped")
    refute has_element?(view, "#manual-fulfillment")
    assert %{fulfillment: :carrier, tracking_number: "CC9EE"} = Order.get!(order.id)

    assert :order_shipped in Enum.map(
             Kirbs.Resources.Notification.list_for_order!(order.id),
             & &1.category
           )
  end

  test "delivered in person finishes the order without an email", %{conn: conn, order: order} do
    {:ok, _} = Order.mark_paid(order)
    {:ok, view, _} = live(admin_conn(conn), ~p"/orders/#{order.id}")

    view |> element("#deliver-in-person") |> render_click()

    assert has_element?(view, "#order-status", "delivered")
    assert has_element?(view, "#order-fulfillment")
    assert has_element?(view, "#next-step[data-step=done]")
    assert has_element?(view, "#progress-delivered")
    refute has_element?(view, "#progress-shipped")
    assert has_element?(view, "#order-timeline [data-kind=status_changed]", "Delivered in person")

    assert %{status: :delivered, fulfillment: :in_person, delivered_at: %DateTime{}} =
             Order.get!(order.id)

    refute :order_shipped in Enum.map(
             Kirbs.Resources.Notification.list_for_order!(order.id),
             & &1.category
           )
  end

  test "an item of a refunded order can be marked lost", %{conn: conn, order: order, item: item} do
    {:ok, order} = Order.mark_paid(order)
    {:ok, order} = Order.refund(order, %{cancel_reason: "ei leia"})
    [order_item] = Ash.load!(order, :order_items).order_items

    {:ok, view, _} = live(admin_conn(conn), ~p"/orders/#{order.id}")
    refute has_element?(view, "#lost-#{order_item.id}")

    view |> element("#mark-lost-#{order_item.id}") |> render_click()

    lost = Item.get!(item.id)
    assert lost.status == :lost
    assert lost.kirbs_status == :sold
    assert is_nil(lost.sold_price) and is_nil(lost.sold_at)
    assert Decimal.equal?(Accounting.client_share(lost), 0)
    assert has_element?(view, "#lost-#{order_item.id}")
    refute has_element?(view, "#mark-lost-#{order_item.id}")
    assert Enum.any?(OrderEvent.list_for_order!(order.id), &(&1.kind == :item_lost))
  end

  test "items of an open order have no lost button", %{conn: conn, order: order} do
    {:ok, order} = Order.mark_paid(order)
    [order_item] = Ash.load!(order, :order_items).order_items

    {:ok, view, _} = live(admin_conn(conn), ~p"/orders/#{order.id}")
    refute has_element?(view, "#mark-lost-#{order_item.id}")
  end

  test "unknown order redirects back", %{conn: conn} do
    assert {:error, {:live_redirect, %{to: "/orders"}}} =
             live(admin_conn(conn), ~p"/orders/#{Ecto.UUID.generate()}")
  end
end
