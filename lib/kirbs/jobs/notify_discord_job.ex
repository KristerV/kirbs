defmodule Kirbs.Jobs.NotifyDiscordJob do
  @moduledoc "Posts a new paid order to the Discord webhook. Enqueued by `Order.mark_paid`."
  use Oban.Worker, queue: :default, max_attempts: 5

  alias Kirbs.Services.Orders.NotifyDiscord

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"order_id" => order_id}}) do
    with {:ok, _result} <- NotifyDiscord.run(order_id) do
      :ok
    end
  end
end
