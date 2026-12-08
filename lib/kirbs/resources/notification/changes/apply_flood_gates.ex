defmodule Kirbs.Resources.Notification.Changes.ApplyFloodGates do
  @moduledoc """
  Decides, from the rows already sent, whether a new notification may go out. If not, the row is
  still written, as `blocked` with the reason. Checked in order:

    * the category is switched off (`Kirbs.Notifications.Categories.paused?/1`)
    * the recipient got 5 or more in the last hour (not for staff emails: one per order)
    * the category sent 50 or more in the last hour (a runaway bug)
  """
  use Ash.Resource.Change

  alias Kirbs.Notifications.Categories
  alias Kirbs.Resources.Notification

  @per_recipient_per_hour 5
  @per_category_per_hour 50
  @recipient_exempt [:staff_new_order]

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      category = Ash.Changeset.get_attribute(changeset, :category)
      recipient = Ash.Changeset.get_attribute(changeset, :recipient)
      since = DateTime.add(DateTime.utc_now(), -1, :hour)

      case blocked_reason(category, recipient, since) do
        nil ->
          changeset

        reason ->
          changeset
          |> Ash.Changeset.force_change_attribute(:status, :blocked)
          |> Ash.Changeset.force_change_attribute(:blocked_reason, reason)
      end
    end)
  end

  defp blocked_reason(category, recipient, since) do
    cond do
      Categories.paused?(category) ->
        "category switched off"

      category not in @recipient_exempt and
          Notification.count_recent_for_recipient!(recipient, since) >= @per_recipient_per_hour ->
        "recipient limit: #{@per_recipient_per_hour}/hour"

      Notification.count_recent_for_category!(category, since) >= @per_category_per_hour ->
        "category limit: #{@per_category_per_hour}/hour"

      true ->
        nil
    end
  end
end
