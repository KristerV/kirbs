defmodule Kirbs.Resources.NotificationTest do
  use Kirbs.DataCase
  use Oban.Testing, repo: Kirbs.Repo
  import Swoosh.TestAssertions

  alias Kirbs.Jobs.DeliverNotificationJob
  alias Kirbs.Notifications.Categories
  alias Kirbs.Resources.Notification
  alias Kirbs.Services.Notifications.EnqueueEmail

  defp email(to \\ "mari@example.com", subject \\ "Tere") do
    Swoosh.Email.new()
    |> Swoosh.Email.to({"Mari", to})
    |> Swoosh.Email.subject(subject)
    |> Swoosh.Email.text_body("Body")
  end

  defp queue(opts \\ [], to \\ "mari@example.com", category \\ :order_paid),
    do: EnqueueEmail.run(email(to), category, opts)

  test "enqueue logs the email as queued with a delivery job" do
    assert {:ok, n} = queue(dedupe_key: "order_paid:1")
    assert n.status == :queued
    assert n.recipient == "mari@example.com"
    assert n.recipient_name == "Mari"
    assert n.subject == "Tere"
    assert_enqueued(worker: DeliverNotificationJob, args: %{notification_id: n.id})
  end

  test "the same dedupe key is sent once: the index bounces the duplicate" do
    {:ok, first} = queue(dedupe_key: "order_paid:1")
    {:ok, second} = queue(dedupe_key: "order_paid:1")

    assert second.id == first.id
    assert [_] = Notification.list_recent!()
    assert [_] = all_enqueued(worker: DeliverNotificationJob)
  end

  test "rows without a dedupe key never conflict" do
    {:ok, a} = queue()
    {:ok, b} = queue()
    assert a.id != b.id
  end

  test "recipient limit: the 6th email in an hour is logged as blocked" do
    for _ <- 1..5, do: {:ok, %{status: :queued}} = queue()

    assert {:ok, %{status: :blocked, blocked_reason: "recipient limit: 5/hour"}} = queue()
    assert {:ok, %{status: :queued}} = queue([], "other@example.com")
    assert length(all_enqueued(worker: DeliverNotificationJob)) == 6
  end

  test "staff emails skip the recipient limit" do
    for _ <- 1..6, do: {:ok, %{status: :queued}} = queue([], "mara@example.com", :staff_new_order)
  end

  test "category limit: 50 an hour" do
    for i <- 1..50, do: {:ok, %{status: :queued}} = queue([], "b#{i}@example.com")

    assert {:ok, %{status: :blocked, blocked_reason: "category limit: 50/hour"}} =
             queue([], "late@example.com")
  end

  test "a switched off category is blocked" do
    {:ok, _} = Categories.set_paused(:order_paid, true)
    assert {:ok, %{status: :blocked, blocked_reason: "category switched off"}} = queue()
    refute_enqueued(worker: DeliverNotificationJob)

    {:ok, _} = Categories.set_paused(:order_paid, false)
    assert {:ok, %{status: :queued}} = queue()
  end

  test "the job sends the email and marks the row sent" do
    {:ok, n} =
      email()
      |> Swoosh.Email.reply_to({"Buyer", "buyer@example.com"})
      |> EnqueueEmail.run(:staff_new_order)

    assert :ok = perform_job(DeliverNotificationJob, %{notification_id: n.id})

    assert_email_sent(fn sent ->
      assert sent.to == [{"Mari", "mari@example.com"}]
      assert sent.reply_to == {"Buyer", "buyer@example.com"}
      assert sent.subject == "Tere"
    end)

    sent = Ash.get!(Notification, n.id)
    assert sent.status == :sent
    assert sent.attempts == 1
    assert sent.sent_at

    # a repeated job doesn't send twice
    assert :ok = perform_job(DeliverNotificationJob, %{notification_id: n.id})
    assert_no_email_sent()
  end

  test "a category switched off after queueing blocks at delivery" do
    {:ok, n} = queue()
    {:ok, _} = Categories.set_paused(:order_paid, true)

    assert :ok = perform_job(DeliverNotificationJob, %{notification_id: n.id})
    assert_no_email_sent()
    assert %{status: :blocked} = Ash.get!(Notification, n.id)
  end

  test "retry re-queues a blocked notification past the gates" do
    {:ok, _} = Categories.set_paused(:order_paid, true)
    {:ok, n} = queue()
    {:ok, _} = Categories.set_paused(:order_paid, false)

    assert {:ok, %{status: :queued, blocked_reason: nil}} = Notification.retry(n)
    assert_enqueued(worker: DeliverNotificationJob, args: %{notification_id: n.id})
    assert {:error, _} = n.id |> then(&Ash.get!(Notification, &1)) |> Notification.retry()
  end
end
