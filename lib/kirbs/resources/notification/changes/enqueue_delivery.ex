defmodule Kirbs.Resources.Notification.Changes.EnqueueDelivery do
  @moduledoc """
  Inserts the `DeliverNotificationJob` in the same transaction as the row, so a queued row always
  has its job. Skips blocked rows and duplicates (a skipped upsert returns the existing row).
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, notification ->
      if notification.status == :queued and !notification.__metadata__[:upsert_skipped] do
        {:ok, _job} =
          %{notification_id: notification.id}
          |> Kirbs.Jobs.DeliverNotificationJob.new()
          |> Oban.insert()
      end

      {:ok, notification}
    end)
  end
end
