defmodule Kirbs.Jobs.CheckSoldItemsJob do
  @moduledoc """
  Background job to check Yaga for sold items and update their status.
  Runs every 10 minutes via Oban cron, can also be triggered manually.
  """

  use Oban.Worker,
    queue: :yaga,
    max_attempts: 3

  require Logger

  alias Kirbs.Services.Yaga.SoldChecker

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    Logger.info("CheckSoldItemsJob: Starting sold items check")

    case SoldChecker.run() do
      {:ok, %{errors: errors} = result} ->
        summary =
          "Marked #{result.marked_sold} sold, #{result.marked_unsold} unsold, " <>
            "held #{result.held}, released #{result.released}"

        if errors == [] do
          Logger.info("CheckSoldItemsJob: #{summary}")
        else
          Logger.warning(
            "CheckSoldItemsJob: #{summary} with #{length(errors)} errors: #{inspect(errors)}"
          )
        end

        :ok

      {:error, reason} ->
        Logger.error("CheckSoldItemsJob: Failed - #{inspect(reason)}")
        {:error, reason}
    end
  end
end
