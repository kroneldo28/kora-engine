defmodule KoraWeb.PageControllerTest do
  use KoraWeb.ConnCase

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert html_response(conn, 200) =~ "Build"
    assert html_response(conn, 200) =~ "Thriving"
    assert html_response(conn, 200) =~ "Communities"
  end

  test "GET /pricing", %{conn: conn} do
    conn = get(conn, ~p"/pricing")
    assert html_response(conn, 200) =~ "Pricing"
  end

  test "GET /about", %{conn: conn} do
    conn = get(conn, ~p"/about")
    assert html_response(conn, 200) =~ "About Kora"
  end
end
