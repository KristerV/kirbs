defmodule Kirbs.Services.Orders.NotifyNewOrderTest do
  use Kirbs.DataCase
  import Swoosh.TestAssertions
  import Kirbs.ShopFixtures

  use Oban.Testing, repo: Kirbs.Repo

  alias Kirbs.Resources.{Notification, Order}
  alias Kirbs.Services.Orders.NotifyDiscord

  @buyer %{
    buyer_name: "Mari Maasikas",
    buyer_email: "mari@example.com",
    buyer_phone: "5551234",
    delivery_method: :omniva_parcel_machine,
    pickup_point_id: "omniva-tallinn-ulemiste"
  }

  setup do
    seed_shop!()
    item = item!(bag!(), %{listed_price: 30})
    {:ok, order} = Order.start([item.id])
    {:ok, order} = Order.submit(order, @buyer)
    {:ok, order} = Order.mark_paid(order)
    %{order: order}
  end

  test "new_order email goes to staff with the order", %{order: order} do
    staff = Enum.find(Notification.list_for_order!(order.id), &(&1.category == :staff_new_order))
    assert :ok = perform_job(Kirbs.Jobs.DeliverNotificationJob, %{notification_id: staff.id})

    assert_email_sent(fn email ->
      assert email.to == [{"Mara", "mara.viirsaar@gmail.com"}]
      assert email.reply_to == {"Mari Maasikas", "mari@example.com"}
      assert email.subject =~ order.reference
      assert email.text_body =~ "/orders/#{order.id}"
    end)
  end

  describe "discord" do
    setup do
      previous = Application.get_env(:kirbs, :discord)
      on_exit(fn -> Application.put_env(:kirbs, :discord, previous) end)
      :ok
    end

    test "does nothing without a webhook", %{order: order} do
      Application.put_env(:kirbs, :discord, webhook_url: nil)
      assert {:ok, :disabled} = NotifyDiscord.run(order.id)
    end

    test "posts the order to the webhook", %{order: order} do
      Application.put_env(:kirbs, :discord, webhook_url: "https://discord.test/hook")
      test_pid = self()

      Req.Test.stub(NotifyDiscord, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_pid, {:posted, Jason.decode!(body)})
        Plug.Conn.send_resp(conn, 204, "")
      end)

      assert {:ok, :sent} = NotifyDiscord.run(order.id)
      assert_received {:posted, %{"content" => content}}
      assert content =~ order.reference
    end

    test "a failing webhook is an error so the job retries", %{order: order} do
      Application.put_env(:kirbs, :discord, webhook_url: "https://discord.test/hook")
      Req.Test.stub(NotifyDiscord, &Plug.Conn.send_resp(&1, 500, "nope"))
      assert {:error, {:discord, 500, _}} = NotifyDiscord.run(order.id)
    end
  end
end
