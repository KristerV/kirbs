defmodule Kirbs.Jobs.DelistFromYagaJob do
  @moduledoc "Hides an item's Yaga listing after it sold on kirbs (see Yaga.RequestDelist)."

  use Oban.Worker,
    queue: :yaga,
    max_attempts: 10,
    unique: [period: 60, keys: [:item_id]]

  alias Kirbs.Services.Yaga.RequestDelist

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"item_id" => item_id}}) do
    with {:ok, _result} <- RequestDelist.run(item_id), do: :ok
  end
end
