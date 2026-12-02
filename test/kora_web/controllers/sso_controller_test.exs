defmodule KoraWeb.SsoControllerTest do
  use KoraWeb.ConnCase, async: false

  import Kora.Fixtures
  alias Kora.Sso

  @secret "secret-de-test-assez-long-pour-hmac"

  setup %{conn: conn} do
    Application.put_env(:kora, :sso_secret, @secret)
    Application.put_env(:kora, :frame_ancestors, ["https://patrimoware.com"])

    on_exit(fn ->
      Application.put_env(:kora, :sso_secret, nil)
      Application.put_env(:kora, :frame_ancestors, [])
    end)

    account_fixture()
    %{conn: %{conn | host: "club.lvh.me"}}
  end

  defp pass(overrides \\ %{}), do: sso_claims(overrides) |> Sso.encode(@secret)

  test "a pass opens a session, without CSRF token, and lands on the room", %{conn: conn} do
    conn = post(conn, ~p"/sso", %{"token" => pass()})
    assert redirected_to(conn) == ~p"/salons"
    assert get_resp_header(conn, "x-frame-options") == []
    assert [csp] = get_resp_header(conn, "content-security-policy")
    assert csp == "base-uri 'self'; frame-ancestors 'self' https://patrimoware.com;"

    assert html_response(get(recycle(conn), ~p"/salons"), 200) =~ "Vos retours"
  end

  test "a forged pass is refused and says what to do", %{conn: conn} do
    conn = post(conn, ~p"/sso", %{"token" => sso_claims() |> Sso.encode("autre")})
    assert html_response(conn, 403) =~ "Rechargez la page du club"
  end

  test "the salon asked for must be one of the member's", %{conn: conn} do
    conn = post(conn, ~p"/sso", %{"token" => pass(), "salon" => "999999"})
    assert redirected_to(conn) == ~p"/salons"
  end

  test "the salon asked for may be given by its key (D031)", %{conn: conn} do
    conn = post(conn, ~p"/sso", %{"token" => pass(), "salon" => "land:BY"})
    assert "/salons/" <> _ = redirected_to(conn)
  end
end
