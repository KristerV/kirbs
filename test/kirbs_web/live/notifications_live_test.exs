defmodule KirbsWeb.NotificationsLiveTest do
  use KirbsWeb.ConnCase
  use Oban.Testing, repo: Kirbs.Repo

  import Phoenix.LiveViewTest

  alias Kirbs.Notifications.Categories
  alias Kirbs.Resources.Notification
  alias Kirbs.Services.Notifications.EnqueueEmail

  defp admin_conn(conn) do
    user =
      Ash.create!(
        Kirbs.Accounts.User,
        %{
          email: "admin#{System.unique_integer([:positive])}@example.com",
          password: "supersecret123",
          password_confirmation: "supersecret123"
        },
        action: :register_with_password,
        authorize?: false
      )

    conn
    |> Phoenix.ConnTest.init_test_session(%{})
    |> AshAuthentication.Plug.Helpers.store_in_session(user)
  end

  defp queue(category, subject) do
    Swoosh.Email.new()
    |> Swoosh.Email.to("mari@example.com")
    |> Swoosh.Email.subject(subject)
    |> Swoosh.Email.text_body("Body")
    |> EnqueueEmail.run(category)
  end

  test "requires login", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/login"}}} = live(conn, ~p"/notifications")
  end

  test "lists notifications and filters by category", %{conn: conn} do
    {:ok, paid} = queue(:order_paid, "Paid mail")
    {:ok, staff} = queue(:staff_new_order, "Staff mail")

    {:ok, view, _} = live(admin_conn(conn), ~p"/notifications")
    assert has_element?(view, "#category-order_paid")
    assert has_element?(view, "#notifications-#{paid.id}")
    assert has_element?(view, "#notifications-#{staff.id}")

    {:ok, view, _} = live(admin_conn(conn), ~p"/notifications?category=staff_new_order")
    refute has_element?(view, "#notifications-#{paid.id}")
    assert has_element?(view, "#notifications-#{staff.id}")
  end

  test "switching a category off and retrying a blocked one", %{conn: conn} do
    {:ok, view, _} = live(admin_conn(conn), ~p"/notifications")

    view |> element("#toggle-order_paid") |> render_click()
    assert Categories.paused?(:order_paid)

    {:ok, blocked} = queue(:order_paid, "Paid mail")
    assert blocked.status == :blocked

    view |> element("#toggle-order_paid") |> render_click()
    refute Categories.paused?(:order_paid)

    {:ok, view, _} = live(admin_conn(conn), ~p"/notifications")
    view |> element("#retry-#{blocked.id}") |> render_click()

    assert %{status: :queued} = Ash.get!(Notification, blocked.id)
    refute has_element?(view, "#retry-#{blocked.id}")
  end
end
