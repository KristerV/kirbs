defmodule KirbsWeb.ShopLiveTest do
  use KirbsWeb.ConnCase

  import Phoenix.LiveViewTest
  import Kirbs.ShopFixtures

  setup do
    seed_shop!()
    bag = bag!()

    jacket =
      item!(bag, %{
        category: "lapsed-valisriided-joped",
        brand: "Reima",
        size: "110",
        gender: :boy,
        season: :winter,
        listed_price: 30,
        photos: 2
      })

    pants =
      item!(bag, %{
        category: "lapsed-puksid-luhikesed-puksid",
        brand: "H&M",
        size: "98",
        gender: :girl,
        season: :summer,
        listed_price: 6
      })

    hidden = item!(bag, %{brand: "Hiddenbrand", published: false})
    %{jacket: jacket, pants: pants, hidden: hidden}
  end

  describe "shop index (/)" do
    test "lists published available items only", %{conn: conn} = ctx do
      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#shop-items article", "Reima")
      assert has_element?(view, "#items-#{ctx.jacket.id}")
      assert has_element?(view, "#items-#{ctx.pants.id}")
      refute has_element?(view, "#items-#{ctx.hidden.id}")
      assert has_element?(view, "#shop-count", "2 eset")
      refute has_element?(view, "#shop-hero")
    end

    test "item cards link to the item page and use responsive images", %{conn: conn} = ctx do
      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, ~s(#items-#{ctx.jacket.id} a[href="/p/#{ctx.jacket.slug}"]))
      assert has_element?(view, ~s(#items-#{ctx.jacket.id} img[loading="lazy"][srcset]))
    end

    test "search patches the URL and filters the grid", %{conn: conn} = ctx do
      {:ok, view, _html} = live(conn, ~p"/")

      view |> form("#shop-search-form", %{"q" => "h&m"}) |> render_change()
      assert_patch(view, "/?q=h%26m")

      refute has_element?(view, "#items-#{ctx.jacket.id}")
      assert has_element?(view, "#items-#{ctx.pants.id}")
      assert has_element?(view, "#chip-q")
    end

    test "search params in the URL are applied on first load", %{conn: conn} = ctx do
      {:ok, view, _html} = live(conn, ~p"/?season=summer&sort=price_asc")

      assert has_element?(view, "#items-#{ctx.pants.id}")
      refute has_element?(view, "#items-#{ctx.jacket.id}")
      refute has_element?(view, "#shop-hero")
    end

    test "facet links toggle filters", %{conn: conn} = ctx do
      {:ok, view, _html} = live(conn, ~p"/")

      view |> element("#season-winter") |> render_click()
      assert_patch(view, "/?season=winter")
      refute has_element?(view, "#items-#{ctx.pants.id}")
      assert has_element?(view, "#facet-season")
      assert has_element?(view, "#chip-season")
      refute has_element?(view, "#season-filter")

      view |> element("#chip-season") |> render_click()
      assert_patch(view, "/")
      assert has_element?(view, "#items-#{ctx.pants.id}")
    end

    test "season facet toggles combine and persist when navigating categories",
         %{conn: conn} = ctx do
      {:ok, view, _html} = live(conn, ~p"/?season=winter")

      view |> element("#season-summer") |> render_click()
      assert_patch(view, "/?season=winter%2Csummer")
      assert has_element?(view, "#items-#{ctx.pants.id}")
      assert has_element?(view, "#items-#{ctx.jacket.id}")

      view |> element("#category-link-lapsed-valisriided") |> render_click()
      assert_patch(view, "/k/valisriided?season=winter%2Csummer")
      assert has_element?(view, ~s(#breadcrumbs a[href="/?season=winter%2Csummer"]))
    end

    test "seasons are exclusive: all_year items only match all_year", %{conn: conn} do
      all_year =
        item!(bag!(), %{season: :all_year, brand: "Zara", category: "lapsed-valisriided-joped"})

      {:ok, view, _html} = live(conn, ~p"/?season=winter")
      refute has_element?(view, "#items-#{all_year.id}")

      {:ok, view, _html} = live(conn, ~p"/?season=all_year")
      assert has_element?(view, "#items-#{all_year.id}")
    end

    test "price filter and sort", %{conn: conn} = ctx do
      {:ok, view, _html} = live(conn, ~p"/")

      view |> form("#shop-price-form", %{"max_price" => "10"}) |> render_submit()
      assert_patch(view, "/?max_price=10")
      refute has_element?(view, "#items-#{ctx.jacket.id}")

      view |> form("#shop-sort-form", %{"sort" => "price_desc"}) |> render_change()
      assert_patch(view, "/?max_price=10&sort=price_desc")
    end

    test "empty state", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/?q=nonexistentthing")
      assert has_element?(view, "#shop-empty")
    end

    test "invalid filter params are ignored", %{conn: conn} = ctx do
      {:ok, view, _html} = live(conn, ~p"/?gender=banana&sort=evil&min_price=abc")
      assert has_element?(view, "#items-#{ctx.jacket.id}")
    end

    test "sets SEO meta in the document head", %{conn: conn} do
      html = conn |> get(~p"/") |> html_response(200)
      assert html =~ ~s(property="og:title")
      assert html =~ ~s(<meta name="description")
      assert html =~ ~s(rel="canonical")
    end
  end

  describe "category pages (/k/*path)" do
    test "shows breadcrumbs without the audience and only items of the subtree",
         %{conn: conn} = ctx do
      {:ok, view, _html} = live(conn, ~p"/k/valisriided/joped")

      assert has_element?(view, "#breadcrumbs")
      assert has_element?(view, ~s(#breadcrumbs a[href="/k/valisriided"]), "Välisriided")
      refute has_element?(view, "#breadcrumbs", "Lapsed")
      assert has_element?(view, "#items-#{ctx.jacket.id}")
      refute has_element?(view, "#items-#{ctx.pants.id}")
      refute has_element?(view, "#shop-hero")
    end

    test "family page includes its types and expands them in the sidebar", %{conn: conn} = ctx do
      {:ok, view, _html} = live(conn, ~p"/k/valisriided")

      assert has_element?(view, "#items-#{ctx.jacket.id}")
      refute has_element?(view, "#items-#{ctx.pants.id}")
      assert has_element?(view, "#category-link-lapsed-valisriided-joped")
      refute has_element?(view, "#category-link-lapsed-valisriided-vihmariided")
    end

    test "sidebar lists only families with items, flat on the front page", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#category-link-lapsed-valisriided")
      assert has_element?(view, "#category-link-lapsed-puksid-luhikesed")
      refute has_element?(view, "#category-link-lapsed-valisriided-joped")
      refute has_element?(view, "#category-link-lapsed-jalatsid")
      refute has_element?(view, "#audience-switcher")
    end

    test "gender and age facets, no condition filter", %{conn: conn} do
      {:ok, view, html} = live(conn, ~p"/")

      assert has_element?(view, "#facet-gender")
      assert has_element?(view, "#facet-gender-boy")
      assert has_element?(view, "#facet-gender-girl")
      refute has_element?(view, "#facet-condition")
      refute html =~ "Seisukord"
    end

    test "teen items are offered in the age filter", %{conn: conn} do
      item!(bag!(), %{age_group: :teen, brand: "Teenbrand", category: "lapsed-valisriided-joped"})

      item!(bag!(), %{
        age_group: :adult,
        brand: "Adultbrand",
        category: "lapsed-valisriided-joped"
      })

      {:ok, view, _html} = live(conn, ~p"/")
      assert has_element?(view, "#facet-age_group-teen", "1")
      refute has_element?(view, "#facet-age_group-adult")

      {:ok, view, _html} = live(conn, ~p"/?age_group=teen")
      assert has_element?(view, "#shop-items article", "Teenbrand")
      refute has_element?(view, "#shop-items article", "Adultbrand")
    end

    test "unisex items match boy and girl filters and counts", %{conn: conn} do
      uni =
        item!(bag!(), %{
          gender: :unisex,
          age_group: :toddler,
          brand: "Unibrand",
          category: "lapsed-valisriided-joped"
        })

      {:ok, view, _html} = live(conn, ~p"/?gender=girl")

      assert has_element?(view, "#shop-items article", "Unibrand")
      assert has_element?(view, "#shop-items article", "H&M")
      refute has_element?(view, "#shop-items article", "Reima")
      assert has_element?(view, "#facet-gender-boy", "2")
      assert has_element?(view, "#facet-gender-girl", "2")
      # unisex overlaps boy/girl, so it is not offered as an option of its own
      refute has_element?(view, "#facet-gender-unisex")
      assert has_element?(view, "#facet-age_group-toddler", "1")

      {:ok, view, _html} = live(conn, ~p"/?gender=unisex")
      assert has_element?(view, "#shop-items article", "Unibrand")
      refute has_element?(view, "#shop-items article", "H&M")
      assert uni.gender == :unisex
    end

    test "gender and age params toggle, combine with season and persist", %{conn: conn} do
      item!(bag!(), %{
        gender: :boy,
        age_group: :baby,
        season: :winter,
        brand: "Babybrand",
        category: "lapsed-valisriided-joped"
      })

      {:ok, view, _html} = live(conn, ~p"/?season=winter")

      view |> element("#facet-gender-boy") |> render_click()
      assert_patch(view, "/?gender=boy&season=winter")

      view |> element("#facet-age_group-baby") |> render_click()
      assert_patch(view, "/?age_group=baby&gender=boy&season=winter")
      assert has_element?(view, "#shop-items article", "Babybrand")
      refute has_element?(view, "#shop-items article", "Reima")
      assert has_element?(view, "#chip-gender")

      view |> element("#category-link-lapsed-valisriided") |> render_click()
      assert_patch(view, "/k/valisriided?age_group=baby&gender=boy&season=winter")
      assert has_element?(view, ~s(#breadcrumbs a[href^="/?age_group=baby"]))

      view |> element("#facet-gender-boy") |> render_click()
      assert_patch(view, "/k/valisriided?age_group=baby&season=winter")
    end

    test "sizes and brands are multi-select (OR within a facet)", %{conn: conn} = ctx do
      {:ok, view, _html} = live(conn, ~p"/")

      view |> element("#facet-size-110") |> render_click()
      assert_patch(view, "/?size=110")
      refute has_element?(view, "#items-#{ctx.pants.id}")

      view |> element("#facet-size-98") |> render_click()
      assert_patch(view, "/?size=110%7C98")
      assert has_element?(view, "#items-#{ctx.jacket.id}")
      assert has_element?(view, "#items-#{ctx.pants.id}")
      assert has_element?(view, ~s(#facet-size-98[aria-pressed="true"]))

      view |> element("#facet-brand-Reima") |> render_click()
      assert has_element?(view, "#items-#{ctx.jacket.id}")
      refute has_element?(view, "#items-#{ctx.pants.id}")

      view |> element("#facet-brand-H-M") |> render_click()
      assert has_element?(view, "#items-#{ctx.pants.id}")

      view |> element("#facet-size-110") |> render_click()
      assert_patch(view, "/?brand=Reima%7CH%26M&size=98")
      refute has_element?(view, "#items-#{ctx.jacket.id}")
      assert has_element?(view, "#chip-brand", "Reima, H&M")
    end

    test "size and season stay visible, other filters are collapsed until used", %{conn: conn} do
      item!(bag!(), %{size: "98/104", category: "lapsed-valisriided-joped"})
      item!(bag!(), %{size: "25", category: "lapsed-valisriided-joped"})

      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#quick-filters #facet-season")
      assert has_element?(view, ~s(#sizes-clothing [id="facet-size-98/104"]))
      assert has_element?(view, "#sizes-other:not([open]) #facet-size-25")
      refute has_element?(view, "#filters-panel #facet-size")
      refute has_element?(view, "#filters-panel details[open]")

      {:ok, view, _html} = live(conn, ~p"/?size=25&brand=Reima")
      assert has_element?(view, "#sizes-other[open]")
      assert has_element?(view, "#facet-brand[open]")

      {:ok, view, _html} = live(conn, ~p"/k/valisriided")
      assert has_element?(view, "#filter-categories[open]")
    end

    test "legacy condition param is ignored", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/?condition=good")
      assert has_element?(view, "#shop-items article", "Reima")
      refute has_element?(view, "#chip-condition")
    end

    test "navigating into a family patches", %{conn: conn} = ctx do
      {:ok, view, _html} = live(conn, ~p"/")

      view |> element("#category-link-lapsed-puksid-luhikesed") |> render_click()
      assert_patch(view, "/k/puksid-luhikesed")
      refute has_element?(view, "#items-#{ctx.jacket.id}")
    end

    test "legacy URLs redirect to the new tree", %{conn: conn} do
      assert {:error, {:live_redirect, %{to: "/k/valisriided/joped"}}} =
               live(conn, ~p"/k/lapsed/poisid/talvejakid")

      assert {:error, {:live_redirect, %{to: "/"}}} = live(conn, ~p"/k/lapsed/poisid")
      assert {:error, {:live_redirect, %{to: "/"}}} = live(conn, ~p"/k/lapsed")

      assert {:error, {:live_redirect, %{to: "/k/valisriided"}}} =
               live(conn, ~p"/k/lapsed/valisriided")
    end

    test "removed season leaves redirect to the type leaf and keep the query", %{conn: conn} do
      assert {:error, {:live_redirect, %{to: "/k/valisriided/joped?season=winter"}}} =
               live(conn, ~p"/k/valisriided/talvejakid?season=winter")

      assert {:error, {:live_redirect, %{to: "/k/valisriided/joped?season=winter"}}} =
               live(conn, ~p"/k/valisriided/jakid?season=winter")

      assert {:error, {:live_redirect, %{to: "/k/valisriided/joped"}}} =
               live(conn, ~p"/k/valisriided/uleminekujakid-vestid")

      assert {:error, {:live_redirect, %{to: "/k/kombinesoonid"}}} =
               live(conn, ~p"/k/kombinesoonid/vihmakombinesoonid")

      assert {:error, {:live_redirect, %{to: "/k/jalatsid/saapad"}}} =
               live(conn, ~p"/k/jalatsid/talvesaapad")
    end

    test "removed vihmariided redirects to joped and keeps the query", %{conn: conn} do
      assert {:error, {:live_redirect, %{to: "/k/valisriided/joped?waterproof=true"}}} =
               live(conn, ~p"/k/valisriided/vihmariided?waterproof=true")

      assert {:error, {:live_redirect, %{to: "/k/valisriided/joped"}}} =
               live(conn, ~p"/k/lapsed/valisriided/vihmariided")
    end

    test "unknown category redirects to the shop", %{conn: conn} do
      assert {:error, {:live_redirect, %{to: "/"}}} = live(conn, ~p"/k/does/not/exist")
    end
  end

  describe "item page (/p/:slug)" do
    test "shows gallery, attributes, breadcrumbs and reserve button", %{conn: conn} = ctx do
      {:ok, view, _html} = live(conn, ~p"/p/#{ctx.jacket.slug}")

      assert has_element?(view, "#gallery-main")
      assert has_element?(view, "#gallery-thumbs #thumb-1")
      assert has_element?(view, "#item-attributes", "Reima")
      assert has_element?(view, "#item-price")
      assert has_element?(view, "#breadcrumbs")
      assert has_element?(view, "#add-to-cart")
    end

    test "gallery thumbnails switch the main photo", %{conn: conn} = ctx do
      {:ok, view, _html} = live(conn, ~p"/p/#{ctx.jacket.slug}")
      before = view |> element("#gallery-main") |> render()

      view |> element("#thumb-1") |> render_click()
      refute view |> element("#gallery-main") |> render() == before
    end

    test "add to cart turns the button into a link to the cart", %{conn: conn} = ctx do
      conn = get(conn, ~p"/")
      {:ok, view, _html} = live(conn, ~p"/p/#{ctx.jacket.slug}")

      view |> element("#add-to-cart") |> render_click()
      assert has_element?(view, ~s(#go-to-cart[href="/ostukorv"]))
      assert has_element?(view, "#header-cart-count", "1")
    end

    test "sold items show no reserve button", %{conn: conn} = ctx do
      Kirbs.Resources.Item.update!(ctx.jacket, %{kirbs_status: :sold})
      {:ok, view, _html} = live(conn, ~p"/p/#{ctx.jacket.slug}")

      refute has_element?(view, "#add-to-cart")
      assert has_element?(view, "#unavailable-notice")
    end

    test "unpublished and unknown slugs redirect to the shop", %{conn: conn} = ctx do
      assert {:error, {:live_redirect, %{to: "/"}}} = live(conn, ~p"/p/#{ctx.hidden.slug || "x"}")
      assert {:error, {:live_redirect, %{to: "/"}}} = live(conn, ~p"/p/nope")
    end

    test "renders product SEO tags", %{conn: conn} = ctx do
      html = conn |> get(~p"/p/#{ctx.jacket.slug}") |> html_response(200)
      assert html =~ ~s(property="og:type" content="product")
      assert html =~ "application/ld+json"
      assert html =~ ~s(property="og:image")
    end
  end

  describe "sell page" do
    test "the old landing lives at /saada", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/saada")
      assert html =~ "Käed Vabad Kirbukas"
    end
  end

  describe "multi-category sets" do
    setup ctx do
      valipuksid = Kirbs.Resources.Category.get_by_slug!("lapsed-valisriided-valipuksid")
      vestid = Kirbs.Resources.Category.get_by_slug!("lapsed-valisriided-vestid")

      {:ok, set} =
        Kirbs.Resources.Item.set_extra_categories(ctx.jacket, [valipuksid.id, vestid.id])

      %{set: set}
    end

    test "the set shows up in the primary and the extra category pages", %{conn: conn} = ctx do
      {:ok, view, _html} = live(conn, ~p"/k/valisriided/joped")
      assert has_element?(view, "#items-#{ctx.set.id}")

      {:ok, view, _html} = live(conn, ~p"/k/valisriided/valipuksid")
      assert has_element?(view, "#items-#{ctx.set.id}")
      assert has_element?(view, "#shop-count", "1 ese")
    end

    test "family count is distinct items, leaf counts include extras", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/k/valisriided")

      assert has_element?(view, "#category-link-lapsed-valisriided", "1")
      assert has_element?(view, "#category-link-lapsed-valisriided-joped", "1")
      assert has_element?(view, "#category-link-lapsed-valisriided-valipuksid", "1")
      assert has_element?(view, "#category-link-lapsed-valisriided-vestid", "1")
      assert has_element?(view, "#shop-count", "1 ese")
    end

    test "product page shows breadcrumb of the primary and Leiad ka links", %{conn: conn} = ctx do
      {:ok, view, _html} = live(conn, ~p"/p/#{ctx.set.slug}")

      assert has_element?(view, ~s(#breadcrumbs a[href="/k/valisriided/joped"]))
      assert has_element?(view, "#item-also-in")
      assert has_element?(view, ~s(#item-also-in a[href="/k/valisriided/valipuksid"]))
      assert has_element?(view, ~s(#item-also-in a[href="/k/valisriided/vestid"]))
    end

    test "no Leiad ka line without extras", %{conn: conn} = ctx do
      {:ok, view, _html} = live(conn, ~p"/p/#{ctx.pants.slug}")
      refute has_element?(view, "#item-also-in")
    end
  end

  describe "waterproof" do
    setup ctx do
      wet = Kirbs.Resources.Item.update!(ctx.jacket, %{waterproof: true})
      %{wet: wet}
    end

    test "facet toggle with count, filters the grid and shows a chip", %{conn: conn} = ctx do
      {:ok, view, _html} = live(conn, ~p"/")
      assert has_element?(view, "#facet-waterproof-true", "1")

      view |> element("#facet-waterproof-true") |> render_click()
      assert_patch(view, "/?waterproof=true")
      assert has_element?(view, "#items-#{ctx.wet.id}")
      refute has_element?(view, "#items-#{ctx.pants.id}")
      assert has_element?(view, "#chip-waterproof")

      view |> element("#chip-waterproof") |> render_click()
      assert has_element?(view, "#items-#{ctx.pants.id}")
    end

    test "persists through category links and sits between season and gender", %{conn: conn} do
      {:ok, view, html} = live(conn, ~p"/?waterproof=true")

      assert view |> element("#category-link-lapsed-valisriided") |> render() =~
               "waterproof=true"

      [season, wp, gender] =
        for id <- ["facet-season", "facet-waterproof", "facet-gender"] do
          {pos, _} = :binary.match(html, ~s(id="#{id}"))
          pos
        end

      assert season < wp and wp < gender
    end

    test "product page lists it", %{conn: conn} = ctx do
      {:ok, view, _html} = live(conn, ~p"/p/#{ctx.wet.slug}")
      assert has_element?(view, "#item-attributes", "Veekindel")
    end
  end
end
