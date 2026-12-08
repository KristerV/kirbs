defmodule Kirbs.Jobs.DeliverNotificationJob do
  @moduledoc "Sends one queued `Notification`. Enqueued by `Notification.enqueue` / `retry`."
  use Oban.Worker, queue: :default, max_attempts: 5

  alias Kirbs.Services.Notifications.DeliverNotification

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"notification_id" => id}}) do
    with {:ok, _notification} <- DeliverNotification.run(id) do
      :ok
    end
  end
end
