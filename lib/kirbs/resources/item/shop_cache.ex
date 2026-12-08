defmodule Kirbs.Resources.Item.ShopCache do
  @moduledoc """
  Short-lived ETS cache for the shop's landing pages: `Item.facets` and `Item.landing_page`.
  Only unfiltered and category-only params are cached: those pages get most of the traffic
  (crawlers included) and have a bounded set of keys. Filtered combinations are computed every
  time. TTL comes from `config :kirbs, :shop_cache_ttl_ms` (default 60s, 0 disables).
  """
  use GenServer

  @table __MODULE__
  @default_ttl_ms 60_000

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc """
  Cached result for `params` under `kind` (e.g. `:facets`), computing (and storing) it with
  `fun` when missing or stale.
  """
  def fetch(kind, params, fun) do
    ttl = ttl_ms()

    if ttl > 0 and cacheable?(params) do
      key = {kind, params}
      now = System.monotonic_time(:millisecond)

      case :ets.lookup(@table, key) do
        [{_, expires_at, value}] when expires_at > now ->
          value

        _ ->
          value = fun.()
          :ets.insert(@table, {key, now + ttl, value})
          value
      end
    else
      fun.()
    end
  end

  @doc "Whether these params go through the cache (no filters besides category)."
  def cacheable?(params), do: params |> Map.keys() |> Enum.all?(&(&1 == :category))

  defp ttl_ms, do: Application.get_env(:kirbs, :shop_cache_ttl_ms, @default_ttl_ms)

  @impl true
  def init(nil) do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    {:ok, nil}
  end
end
