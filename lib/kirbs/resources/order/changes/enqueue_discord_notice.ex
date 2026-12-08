defmodule Kirbs.Resources.Order.Changes.EnqueueDiscordNotice do
  @moduledoc "Enqueues `Kirbs.Jobs.NotifyDiscordJob` (new paid order ping) in the action's transaction."
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, order ->
      {:ok, _job} = %{order_id: order.id} |> Kirbs.Jobs.NotifyDiscordJob.new() |> Oban.insert()
      {:ok, order}
    end)
  end
end
