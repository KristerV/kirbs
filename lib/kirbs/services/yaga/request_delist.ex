defmodule Kirbs.Services.Yaga.RequestDelist do
  @moduledoc """
  Takes an item that sold on kirbs off Yaga.

  First stamps `delist_requested_at` on the `YagaListing` (puts it in the admin "needs
  delisting" queue on `/warehouse-sales`), then hides the product on Yaga via
  `Yaga.HideProduct` and marks the listing `:delisted`. If hiding fails, the error is
  returned so the job retries; the listing stays in the manual queue as the fallback.

  Returns `{:ok, :delisted | :not_listed}`.
  """

  alias Kirbs.Resources.YagaListing
  alias Kirbs.Services.Yaga.HideProduct

  def run(item_id) do
    with {:ok, listing} <- find_listing(item_id),
         {:ok, result} <- delist(listing) do
      {:ok, result}
    end
  end

  defp find_listing(item_id) do
    YagaListing.get_by_item(item_id, not_found_error?: false)
  end

  defp delist(%YagaListing{status: :listed} = listing) do
    with {:ok, listing} <- request(listing),
         {:ok, _yaga_id} <- HideProduct.run(listing.yaga_id),
         {:ok, _listing} <- YagaListing.mark_delisted(listing) do
      {:ok, :delisted}
    end
  end

  defp delist(_not_live_or_nil), do: {:ok, :not_listed}

  defp request(%YagaListing{delist_requested_at: nil} = listing),
    do: YagaListing.request_delist(listing)

  defp request(listing), do: {:ok, listing}
end
