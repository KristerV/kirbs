defmodule KirbsWeb.CheckoutLiveTest do
  use KirbsWeb.ConnCase
  use Oban.Testing, repo: Kirbs.Repo

  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions
  import Kirbs.ShopFixtures

  alias Kirbs.Resources.{Item, Order}

  setup do
    seed_shop!()
    bag = bag!()
    item = item!(bag, %{brand: "Reima", listed_price: 30})
    # visit the shop first so the browser has an ab_funnel visitor in the session
    %{item: item, bag: bag}
  end

  defp visit(conn), do: get(conn, ~p"/")

  defp add_to_cart(conn, item) do
    {:ok, view, _html} = live(conn, ~p"/p/#{item.slug}")
    view |> element("#add-to-cart") |> render_click()
    view
  end

  defp checkout(conn, item) do
    conn = visit(conn)
    add_to_cart(conn, item)
    {:ok, view, _html} = live(conn, ~p"/checkout")
    {conn, view}
  end

  describe "cart" do
    test "adding holds the item for an hour in a pending cart", %{conn: conn, item: item} do
      conn = visit(conn)
      view = add_to_cart(conn, item)

      assert has_element?(view, "#in-cart")
      assert has_element?(view, "#header-cart-count", "1")
      assert [%{status: :pending, cart_key: key} = cart] = Order.list_recent!()
      assert key

      held = Item.get!(item.id)
      assert held.kirbs_status == :reserved
      assert held.reserved_until == cart.reserved_until
      assert DateTime.diff(cart.reserved_until, DateTime.utc_now(), :minute) in 58..60
    end

    test "a second item joins the same cart with its own hour; the cart shows the oldest", %{
      conn: conn,
      item: item,
      bag: bag
    } do
      other = item!(bag, %{brand: "Lenne", listed_price: 12})
      conn = visit(conn)
      add_to_cart(conn, item)
      [%{reserved_until: first_deadline}] = Order.list_recent!()

      view = add_to_cart(conn, other)
      assert has_element?(view, "#header-cart-count", "2")

      [cart] = Order.list_recent!()
      assert cart.items_total_cents == 4200
      assert cart.reserved_until == first_deadline
      assert Item.get!(item.id).reserved_until == first_deadline
      assert DateTime.compare(Item.get!(other.id).reserved_until, first_deadline) == :gt
    end

    test "other open tabs of the same browser follow the cart", %{conn: conn, item: item} do
      conn = visit(conn)
      {:ok, other_tab, _html} = live(conn, ~p"/")
      refute has_element?(other_tab, "#header-cart-count")

      add_to_cart(conn, item)
      assert has_element?(other_tab, "#header-cart-count", "1")
    end

    test "another browser sees the item as held, with the time it frees up", %{
      conn: conn,
      item: item
    } do
      conn |> visit() |> add_to_cart(item)

      {:ok, view, _html} = live(build_conn() |> visit(), ~p"/p/#{item.slug}")
      assert has_element?(view, "#held-notice")
      refute has_element?(view, "#add-to-cart")
    end

    test "the cart page lists items with a timer and removing releases the item", %{
      conn: conn,
      item: item
    } do
      conn = visit(conn)
      add_to_cart(conn, item)

      {:ok, view, _html} = live(conn, ~p"/ostukorv")
      assert has_element?(view, "#cart-item-#{item.id}")
      assert has_element?(view, "#cart-hold [phx-hook=Countdown]")
      assert has_element?(view, "#to-checkout")

      view |> element("#remove-#{item.id}") |> render_click()

      assert has_element?(view, "#cart-empty")
      refute has_element?(view, "#header-cart-count")
      assert Item.get!(item.id).kirbs_status == :available
      assert Order.list_recent!() == []
    end

    test "an item whose hour ran out drops out, the rest of the cart stays", %{
      conn: conn,
      item: item,
      bag: bag
    } do
      other = item!(bag, %{brand: "Lenne", listed_price: 12})
      conn = visit(conn)
      add_to_cart(conn, item)
      add_to_cart(conn, other)
      [cart] = Order.list_recent!()
      expire_item!(cart, item)

      {:ok, view, _html} = live(conn, ~p"/ostukorv")
      refute has_element?(view, "#cart-item-#{item.id}")
      assert has_element?(view, "#cart-item-#{other.id}")
      assert has_element?(view, "#header-cart-count", "1")

      cart = Order.get!(cart.id)
      assert cart.status == :pending
      assert cart.items_total_cents == 1200
      assert cart.reserved_until == Item.get!(other.id).reserved_until
      assert Item.get!(item.id).kirbs_status == :available
    end

    test "when every item ran out the cart expires and the next add opens a new one", %{
      conn: conn,
      item: item,
      bag: bag
    } do
      other = item!(bag, %{brand: "Lenne", listed_price: 12})
      conn = visit(conn)
      add_to_cart(conn, item)
      [old] = Order.list_recent!()
      expire_item!(old, item)

      add_to_cart(conn, other)

      assert Order.get!(old.id).status == :cancelled
      assert Item.get!(item.id).kirbs_status == :available

      assert [%{status: :pending, items_total_cents: 1200}] =
               Enum.filter(Order.list_recent!(), &(&1.status == :pending))
    end

    test "a leftover empty cart does not block adding again", %{conn: conn, item: item} do
      conn = visit(conn)
      add_to_cart(conn, item)
      [cart] = Order.list_recent!()
      # the remove went through but deleting the emptied cart did not
      {:ok, _} = Order.remove_item(cart, item.id)

      add_to_cart(conn, item)

      assert [%{status: :pending, items_total_cents: 3000} = fresh] = Order.list_recent!()
      refute fresh.id == cart.id
    end

    test "the expiry job drops only the run-out items of a cart", %{
      conn: conn,
      item: item,
      bag: bag
    } do
      other = item!(bag, %{brand: "Lenne", listed_price: 12})
      conn = visit(conn)
      add_to_cart(conn, item)
      add_to_cart(conn, other)
      [cart] = Order.list_recent!()
      expire_item!(cart, item)

      assert {:ok, _} = Kirbs.Services.Orders.ExpireReservations.run()

      assert %{status: :pending, items_total_cents: 1200} = Order.get!(cart.id)
      assert Item.get!(item.id).kirbs_status == :available
      assert Item.get!(other.id).kirbs_status == :reserved
    end
  end

  # Moves one cart item's hour into the past (item, its order line and the cart's oldest).
  defp expire_item!(cart, item) do
    past = DateTime.add(DateTime.utc_now(), -60, :second)
    id = Ecto.UUID.dump!(item.id)
    Kirbs.Repo.query!("UPDATE items SET reserved_until = $1 WHERE id = $2", [past, id])
    Kirbs.Repo.query!("UPDATE order_items SET held_until = $1 WHERE item_id = $2", [past, id])

    Kirbs.Repo.query!("UPDATE orders SET reserved_until = $1 WHERE id = $2", [
      past,
      Ecto.UUID.dump!(cart.id)
    ])
  end

  describe "checkout" do
    test "shows the cart items, the hold timer and the form", %{conn: conn, item: item} do
      {_conn, view} = checkout(conn, item)

      assert has_element?(view, "#checkout-form")
      assert has_element?(view, "#reservation-timer [phx-hook=Countdown]")
      assert has_element?(view, "#summary-#{item.id}")
      assert has_element?(view, "#order-summary", "30 €")
    end

    test "with an empty cart there is nothing to check out", %{conn: conn} do
      {:ok, view, _html} = live(visit(conn), ~p"/checkout")
      assert has_element?(view, "#checkout-empty")
      assert Order.list_recent!() == []
    end

    test "opening the checkout or an item page reserves nothing", %{conn: conn, item: item} do
      conn = visit(conn)
      {:ok, _view, _html} = live(conn, ~p"/p/#{item.slug}")
      {:ok, _view, _html} = live(conn, ~p"/checkout")

      assert Order.list_recent!() == []
      assert Item.get!(item.id).kirbs_status == :available
    end

    test "choosing a delivery method shows the shipping price and the picker", %{
      conn: conn,
      item: item
    } do
      {_conn, view} = checkout(conn, item)

      view
      |> form("#checkout-form", checkout: %{delivery_method: "dpd_parcel_machine"})
      |> render_change()

      assert has_element?(view, "#pickup-point select")
      assert has_element?(view, "#summary-shipping", "3,99 €")
      assert has_element?(view, "#summary-total", "33,99 €")
    end

    test "only Montonio parcel machines are offered", %{conn: conn, item: item} do
      {_conn, view} = checkout(conn, item)

      assert has_element?(view, "#delivery-omniva_parcel_machine")
      assert has_element?(view, "#delivery-dpd_parcel_machine")
      assert has_element?(view, "#delivery-smartposti_parcel_machine")
      refute has_element?(view, "#delivery-pickup")
      refute has_element?(view, "#payment-manual")
      assert has_element?(view, "#payment-info")
    end

    test "without Montonio keys checkout is closed", %{conn: conn, item: item} do
      conn = visit(conn)
      add_to_cart(conn, item)

      original = Application.get_env(:kirbs, :montonio)
      Application.put_env(:kirbs, :montonio, Keyword.drop(original, [:access_key, :secret_key]))
      on_exit(fn -> Application.put_env(:kirbs, :montonio, original) end)

      {:ok, view, _html} = live(conn, ~p"/checkout")
      assert has_element?(view, "#checkout-unavailable-payments")
    end

    test "in production a failing rates call blocks checkout instead of guessing a price", %{
      conn: conn,
      item: item
    } do
      original = Application.get_env(:kirbs, :montonio)
      Application.put_env(:kirbs, :montonio, Keyword.put(original, :env, :production))
      on_exit(fn -> Application.put_env(:kirbs, :montonio, original) end)
      Kirbs.StubRatesFetcher.fail_with(:boom)

      {_conn, view} = checkout(conn, item)

      assert has_element?(view, "#checkout-unavailable-shipping")
      refute has_element?(view, "#checkout-form")
    end

    test "submit validates required fields", %{conn: conn, item: item} do
      {_conn, view} = checkout(conn, item)

      html =
        view
        |> form("#checkout-form", checkout: %{buyer_name: "", buyer_email: "nope"})
        |> render_submit()

      assert has_element?(view, "#checkout-form")
      assert html =~ "ei ole korrektne e-posti aadress"
      assert [%{status: :pending}] = Order.list_recent!()
    end

    test "tracking: reserved on add, checkout_started on checkout", %{conn: conn, item: item} do
      {_conn, view} = checkout(conn, item)

      view
      |> form("#checkout-form", checkout: %{buyer_email: "mari@example.com"})
      |> render_change()

      events = Enum.map(AbFunnel.Services.Events.all(), & &1.event)
      assert "reserved" in events
      assert "checkout_started" in events
    end
  end

  describe "order page" do
    setup %{item: item} do
      {:ok, order} = Order.start([item.id])

      {:ok, order} =
        Order.submit(order, %{
          buyer_name: "Mari Maasikas",
          buyer_email: "mari@example.com",
          buyer_phone: "5551234",
          delivery_method: :omniva_parcel_machine,
          pickup_point_id: "omniva-tallinn-ulemiste"
        })

      %{token: order.token}
    end

    test "shows the order while awaiting payment", %{conn: conn, token: token} do
      {:ok, view, _html} = live(conn, ~p"/order/#{token}")

      assert has_element?(view, "#order-status[data-status=reserved]")
      assert has_element?(view, "#montonio-awaiting")
      refute has_element?(view, "#bank-instructions")
      assert has_element?(view, "#order-items")
      assert has_element?(view, "#order-delivery", "Ülemiste")
    end

    test "reflects the paid state", %{conn: conn, token: token} do
      {:ok, order} = Order.get_by_token(token)
      {:ok, _} = Order.mark_paid(order)

      {:ok, view, _html} = live(conn, ~p"/order/#{token}")
      assert has_element?(view, "#order-status[data-status=paid]")
      refute has_element?(view, "#montonio-awaiting")
    end

    test "pushes the Meta Purchase once the order is paid", %{conn: conn, token: token} do
      Application.put_env(:kirbs, :meta_pixel, enabled: true, pixel_id: "123456")
      on_exit(fn -> Application.delete_env(:kirbs, :meta_pixel) end)

      {:ok, order} = Order.get_by_token(token)
      {:ok, view, _html} = live(conn, ~p"/order/#{token}")
      refute_push_event(view, "meta_pixel", %{event: "Purchase"})

      {:ok, _} = Order.mark_paid(order)
      send(view.pid, :refresh)

      order_id = order.id
      assert_push_event(view, "meta_pixel", %{event: "Purchase", event_id: ^order_id, data: data})
      assert data["currency"] == "EUR"
      assert data["value"] == order.total_cents / 100
    end

    test "unknown tokens redirect", %{conn: conn} do
      assert {:error, {:live_redirect, %{to: "/"}}} = live(conn, ~p"/order/nope")
    end

    test "emails are built from the order", %{token: token} do
      {:ok, order} = Order.get_by_token(token)
      {:ok, order} = Order.mark_paid(order)
      assert Kirbs.Orders.Emails.build(:paid, order).subject =~ "tasutud"

      {:ok, order} = Order.mark_shipped(order, %{tracking_number: "CC1EE"})
      order = Order.get!(order.id)
      email = Kirbs.Orders.Emails.build(:shipped, order)
      assert email.text_body =~ "CC1EE"
      assert email.to == [{"Mari Maasikas", "mari@example.com"}]
    end

    test "the email job delivers", %{token: token} do
      {:ok, order} = Order.get_by_token(token)
      {:ok, order} = Order.mark_paid(order)

      paid =
        Enum.find(
          Kirbs.Resources.Notification.list_for_order!(order.id),
          &(&1.category == :order_paid)
        )

      assert :ok =
               perform_job(Kirbs.Jobs.DeliverNotificationJob, %{notification_id: paid.id})

      assert_email_sent(subject: "Kirbs: tellimus #{order.reference} on tasutud")
    end
  end

  describe "shop funnel instrumentation" do
    test "shop_visit event records shop_viewed once per call", %{conn: conn} do
      conn = visit(conn)
      {:ok, view, _html} = live(conn, ~p"/")
      assert has_element?(view, "#shop-visit")

      render_hook(view, "shop_visit", %{})
      assert "shop_viewed" in Enum.map(AbFunnel.Services.Events.all(), & &1.event)
    end

    test "item page records item_viewed", %{conn: conn, item: item} do
      conn = visit(conn)
      {:ok, _view, _html} = live(conn, ~p"/p/#{item.slug}")
      assert "item_viewed" in Enum.map(AbFunnel.Services.Events.all(), & &1.event)
    end

    test "the meta pixel hook div renders when a pixel is configured", %{conn: conn} do
      Application.put_env(:kirbs, :meta_pixel, enabled: true, pixel_id: "123456")
      on_exit(fn -> Application.delete_env(:kirbs, :meta_pixel) end)

      {:ok, view, _html} = live(conn, ~p"/")
      assert has_element?(view, ~s(#meta-pixel[phx-hook=MetaPixel][data-pixel-id="123456"]))
    end

    test "the cookie banner and its footer link render only with a pixel", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/privaatsus")
      refute has_element?(view, "#cookie-consent")
      refute has_element?(view, "#footer-cookie-settings")

      Application.put_env(:kirbs, :meta_pixel, enabled: true, pixel_id: "123456")
      on_exit(fn -> Application.delete_env(:kirbs, :meta_pixel) end)

      {:ok, view, _html} = live(conn, ~p"/privaatsus")
      assert has_element?(view, "#cookie-consent[phx-hook=CookieConsent]")
      assert has_element?(view, ~s(#cookie-consent-accept[data-consent="granted"]))
      assert has_element?(view, ~s(#cookie-consent-deny[data-consent="denied"]))
      assert has_element?(view, "#footer-cookie-settings")
    end
  end
end
