defmodule Kirbs.Resources.Item.Actions.LandingPage do
  @moduledoc """
  Implementation of `Item.landing_page`: the first page of `Item.search` (with images and
  category loaded) for the shop's static render. Unfiltered and category-only pages are cached
  in `ShopCache`, so crawlers hitting `/` and `/k/*` don't re-run the search each time; the
  connected LiveView uses `Item.search` directly, so visitors see live data.
  """
  use Ash.Resource.Actions.Implementation

  alias Kirbs.Resources.Item
  alias Kirbs.Resources.Item.ShopCache

  @impl true
  def run(input, _opts, _context) do
    %{params: params, limit: limit} = input.arguments

    {:ok, ShopCache.fetch({:landing_page, limit}, params, fn -> search(params, limit) end)}
  end

  defp search(params, limit) do
    Item.search!(params,
      page: [limit: limit, offset: 0, count: true],
      load: [:images, :category]
    )
  end
end
