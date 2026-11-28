defmodule KirbsWeb.PageControllerTest do
  use KirbsWeb.ConnCase

  test "GET /saada", %{conn: conn} do
    conn = get(conn, ~p"/saada")
    assert html_response(conn, 200) =~ "Käed Vabad Kirbukas"
  end

  test "GET /muuda redirects permanently to /saada", %{conn: conn} do
    conn = get(conn, ~p"/muuda")
    assert conn.status == 301
    assert redirected_to(conn, 301) == ~p"/saada"
  end
end
