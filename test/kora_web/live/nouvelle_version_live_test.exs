defmodule KoraWeb.NouvelleVersionLiveTest do
  # Changes the endpoint's static manifest: not async.
  use KoraWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Kora.Fixtures

  @livree %{"assets/css/app.css" => "assets/css/app-nouvelle.css"}

  setup %{conn: conn} do
    account = account_fixture()
    user = user_fixture(account, %{"name" => "Awa"})
    room = room_of(user)

    # config_change replaces the endpoint's whole configuration: pass it all.
    config = Application.get_env(:kora, KoraWeb.Endpoint)

    livrer = fn latest ->
      KoraWeb.Endpoint.config_change(
        [{KoraWeb.Endpoint, Keyword.put(config, :cache_static_manifest_latest, latest)}],
        []
      )
    end

    livrer.(@livree)
    on_exit(fn -> livrer.(nil) end)

    %{conn: %{conn | host: "club.lvh.me"} |> sign_in(user), room: room}
  end

  test "a page opened before a delivery reloads, on the room it showed", %{conn: conn, room: room} do
    conn =
      put_connect_params(conn, %{
        "_track_static" => ["http://club.lvh.me/assets/css/app-ancienne.css?vsn=d"]
      })

    assert {:error, {:redirect, %{to: to}}} = live(conn, ~p"/salons/#{room.id}")
    assert to =~ "/salons/#{room.id}"
  end

  test "a page with the delivered stylesheet stays", %{conn: conn, room: room} do
    conn =
      put_connect_params(conn, %{
        "_track_static" => ["http://club.lvh.me/assets/css/app-nouvelle.css?vsn=d"]
      })

    assert {:ok, _view, html} = live(conn, ~p"/salons/#{room.id}")
    assert html =~ room.name
  end
end
