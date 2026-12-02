defmodule KoraWeb.StatsLiveTest do
  use KoraWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Kora.Fixtures

  setup %{conn: conn} do
    account = account_fixture()
    member = user_fixture(account, %{"name" => "Awa"})
    room = room_of(member)

    for body <- ~w(un deux trois),
        do:
          {:ok, _} =
            Kora.Messaging.create_message(member, room, %{
              "body" => body,
              "client_message_id" => Ecto.UUID.generate()
            })

    %{account: account, member: member, conn: %{conn | host: "club.lvh.me"}}
  end

  test "an administrator sees the club's numbers and its rooms with their owners", %{
    conn: conn,
    account: account
  } do
    admin = admin_fixture(account)
    {:ok, _view, html} = live(sign_in(conn, admin), ~p"/statistiques")
    assert html =~ "Messages, 7 jours"
    assert html =~ "Vos retours"
    assert html =~ "Awa"
  end

  test "a member is sent back to the rooms", %{conn: conn, member: member} do
    assert {:error, {:live_redirect, %{to: "/salons"}}} =
             live(sign_in(conn, member), ~p"/statistiques")
  end

  test "only an administrator rewrites a room's description", %{account: account, member: member} do
    room = room_of(member)
    assert {:error, :forbidden} = Kora.Messaging.update_description(member, room, "Autre")

    {:ok, room} =
      Kora.Messaging.update_description(admin_fixture(account), room, "  Vos idées, vos soucis. ")

    assert room.description == "Vos idées, vos soucis."
  end
end
