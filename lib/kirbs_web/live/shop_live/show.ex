defmodule KirbsWeb.ShopLive.Show do
  @moduledoc """
  Public item page `/p/:slug`: photo gallery, attributes, breadcrumbs and a "Lisa ostukorvi"
  button, which reserves the item in the browser's cart for an hour
  (`Kirbs.Services.Orders.AddToCart`).

  Funnel tracking: `item_viewed` in `mount/3`, `reserved` (pixel AddToCart) on add.
  """
  use KirbsWeb, :live_view

  import KirbsWeb.ShopComponents

  alias Kirbs.Resources.{Category, Item}
  alias Kirbs.Services.Orders.AddToCart
  alias KirbsWeb.LiveCart
  alias KirbsWeb.Shop.{CategoryTree, Labels}

  def mount(%{"slug" => slug}, _session, socket) do
    case Item.get_published_by_slug(slug, not_found_error?: false) do
      {:ok, %Item{} = item} ->
        {:ok,
         socket
         |> assign(:item, item)
         |> assign(:current, 0)
         |> assign_page(item)
         |> track_view(item)}

      _ ->
        {:ok,
         socket
         |> put_flash(:error, "Seda toodet ei leitud")
         |> push_navigate(to: ~p"/")}
    end
  end

  def handle_event("select_photo", %{"index" => index}, socket) do
    max = length(socket.assigns.photos) - 1

    case Integer.parse(index) do
      {i, ""} when i >= 0 and i <= max -> {:noreply, assign(socket, :current, i)}
      _ -> {:noreply, socket}
    end
  end

  def handle_event("add_to_cart", _params, socket) do
    item = socket.assigns.item

    attrs = %{
      ab_visitor_id: socket.assigns[:ab_funnel_visitor_id],
      ab_assignments: socket.assigns[:ab_funnel_assignments]
    }

    case AddToCart.run(socket.assigns.cart_key, item.id, attrs) do
      {:ok, cart} ->
        {:noreply,
         socket
         |> LiveCart.put_cart(cart)
         |> KirbsWeb.Track.event(:reserved, item_meta(item))}

      {:error, _} ->
        item = Item.get_published_by_slug!(item.slug)

        {:noreply,
         socket
         |> assign(:item, item)
         |> assign_availability(item)
         |> put_flash(:error, "Seda eset ei saa enam ostukorvi lisada")}
    end
  end

  defp item_meta(item) do
    %{
      item_id: item.id,
      content_ids: [item.id],
      content_name: item_title(item),
      value: item.listed_price && Decimal.to_float(item.listed_price),
      currency: "EUR"
    }
  end

  defp in_cart?(nil, _item), do: false
  defp in_cart?(cart, item), do: Enum.any?(cart.order_items, &(&1.item_id == item.id))

  defp held_in_cart(cart, item) do
    oi = Enum.find(cart.order_items, &(&1.item_id == item.id))
    oi.held_until || cart.reserved_until
  end

  # Reserved for someone else: the hold has not run out yet.
  defp held_until(item) do
    if (item.kirbs_status == :reserved and item.reserved_until) &&
         DateTime.compare(item.reserved_until, DateTime.utc_now()) == :gt,
       do: item.reserved_until
  end

  defp assign_availability(socket, item) do
    socket
    |> assign(:held_until, held_until(item))
    |> assign(
      :available?,
      item.kirbs_status == :available or
        (item.kirbs_status == :reserved and is_nil(held_until(item)))
    )
  end

  defp big_button(tone \\ :orange) do
    [
      "flex w-full items-center justify-center gap-2 rounded-full px-8 py-4 text-lg font-extrabold text-white shadow-lg transition hover:-translate-y-0.5 hover:shadow-xl sm:w-auto sm:min-w-72",
      case tone do
        :orange ->
          "bg-orange-500 shadow-orange-500/30 hover:bg-orange-600 hover:shadow-orange-500/40"

        :dark ->
          "bg-stone-900 shadow-stone-900/20 hover:bg-stone-700"
      end
    ]
  end

  defp format_clock(dt) do
    dt |> DateTime.shift_zone!("Europe/Tallinn") |> Calendar.strftime("%H:%M")
  end

  defp track_view(socket, item) do
    KirbsWeb.Track.event(socket, :item_viewed, %{
      item_id: item.id,
      content_ids: [item.id],
      content_name: item_title(item),
      value: item.listed_price && Decimal.to_float(item.listed_price),
      currency: "EUR"
    })
  end

  defp assign_page(socket, item) do
    photos = photos(item)
    tree = CategoryTree.build(Category.list_all!())
    title = item_title(item)

    socket
    |> assign(:photos, photos)
    |> assign(:crumbs, crumbs(tree, item))
    |> assign(:also_in, also_in(tree, item))
    |> assign(:attributes, attributes(item))
    |> assign_availability(item)
    |> assign(:page_title, "#{title} | Kirbs")
    |> assign(:meta, %{
      description: description(item, title),
      path: ~p"/p/#{item.slug}",
      image: photos |> List.first() |> then(&(&1 && ~p"/img/1280/#{&1.id}")),
      type: "product",
      jsonld: jsonld(item, title, photos)
    })
  end

  defp crumbs(tree, item) do
    trail =
      case item.category && CategoryTree.get(tree, item.category.id) do
        nil ->
          []

        category ->
          for node <- CategoryTree.trail(tree, category) do
            {node.name_et, ~p"/k/#{CategoryTree.segments(tree, node)}"}
          end
      end

    last = Enum.join(Enum.reject([item.brand, item.size], &(&1 in [nil, ""])), " ")
    [{"Pood", ~p"/"}] ++ trail ++ [{if(last == "", do: "Toode", else: last), nil}]
  end

  # "Leiad ka" links: the extra categories of a set (the primary one is in the breadcrumbs).
  defp also_in(tree, item) do
    for extra <- item.extra_categories, category = CategoryTree.get(tree, extra.id) do
      {category.name_et, ~p"/k/#{CategoryTree.segments(tree, category)}"}
    end
  end

  defp attributes(item) do
    [
      {"Bränd", item.brand},
      {"Suurus", item.size},
      {"Vanus", Labels.label(:age_group, item.age_group)},
      {"Sugu", Labels.label(:gender, item.gender)},
      {"Hooaeg", Labels.label(:season, item.season)},
      {"Veekindel", if(item.waterproof, do: "Jah")},
      {"Värv", item.colors && Enum.join(item.colors, ", ")},
      {"Materjal", item.materials && Enum.join(item.materials, ", ")}
    ]
    |> Enum.reject(fn {_label, value} -> value in [nil, ""] end)
  end

  defp description(item, title) do
    [title, item.description, Labels.price(item.listed_price)]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(". ")
    |> String.slice(0, 200)
  end

  defp jsonld(item, title, photos) do
    %{
      "@context" => "https://schema.org",
      "@type" => "Product",
      "name" => title,
      "description" => item.description || title,
      "brand" => item.brand && %{"@type" => "Brand", "name" => item.brand},
      "image" => Enum.map(photos, &KirbsWeb.SeoComponents.absolute(~p"/img/1280/#{&1.id}")),
      "itemCondition" => "https://schema.org/UsedCondition",
      "offers" => %{
        "@type" => "Offer",
        "url" => KirbsWeb.SeoComponents.absolute(~p"/p/#{item.slug}"),
        "priceCurrency" => "EUR",
        "price" => item.listed_price && Decimal.to_string(item.listed_price, :normal),
        "availability" =>
          if(item.kirbs_status == :available,
            do: "https://schema.org/InStock",
            else: "https://schema.org/SoldOut"
          )
      }
    }
  end
end
