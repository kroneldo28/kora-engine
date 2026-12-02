defmodule KoraWeb.MessagesPrivesLiveTest do
  @moduledoc "Messages privés, blocage et épingle, côté écran (D030)."
  use KoraWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Kora.Fixtures

  alias Kora.{Direct, Messaging}

  setup do
    account = account_fixture()
    awa = user_fixture(account, %{"name" => "Awa Diallo"})
    ben = user_fixture(account, %{"name" => "Ben Martin"})
    admin = admin_fixture(account)
    %{account: account, awa: awa, ben: ben, admin: admin, room: room_of(awa)}
  end

  defp conn_for(user), do: build_conn() |> Map.put(:host, "club.lvh.me") |> sign_in(user)

  defp say(user, room, body) do
    {:ok, message} =
      Messaging.create_message(user, room, %{
        "body" => body,
        "client_message_id" => Ecto.UUID.generate()
      })

    message
  end

  test "depuis la fiche, on écrit en privé ; l'autre reçoit, sous notre nom", %{
    awa: awa,
    ben: ben,
    room: room
  } do
    say(ben, room, "Bonjour à tous")
    {:ok, view, _} = live(conn_for(awa), ~p"/salons/#{room.id}")
    {:ok, ben_view, _} = live(conn_for(ben), ~p"/salons/#{room.id}")

    render_click(view, "profile", %{"id" => ben.id})
    assert render(view) =~ "Écrire un message privé"

    render_click(view, "ecrire", %{"id" => ben.id})
    direct = Messaging.get_room(awa, Direct.trouver_ou_creer(awa, ben).id)
    assert_patch(view, ~p"/salons/#{direct.id}")
    assert render(view) =~ "visible de vous deux seulement"

    view |> form("#composer", message: %{body: "Un **mot** pour toi"}) |> render_submit()
    assert has_element?(view, "#messages strong", "mot")

    # Chez Ben, la liste des messages privés, fermée, signale le nouveau ;
    # ouverte, elle montre la conversation sous le nom d'Awa.
    render_click(ben_view, "liste", %{"liste" => "prives"})
    refute has_element?(ben_view, "#liste-prives")
    assert has_element?(ben_view, ~s(button[phx-value-liste="prives"]), "1")
    render_click(ben_view, "liste", %{"liste" => "prives"})
    assert has_element?(ben_view, "#liste-prives", "Awa Diallo")
  end

  test "en arrivant, le club ouvre un salon, même quand un message privé est plus récent", %{
    awa: awa,
    admin: admin
  } do
    {:ok, direct} = Direct.ouvrir(admin, awa)
    say(admin, direct, "Bonjour Awa")

    {:ok, view, _} = live(conn_for(awa), ~p"/salons")
    render_hook(view, "open-first", %{})
    path = assert_patch(view)
    refute path == ~p"/salons/#{direct.id}"
  end

  test "les deux listes se plient chacune de son côté, et le navigateur s'en souvient", %{
    awa: awa,
    room: room
  } do
    {:ok, view, _} = live(conn_for(awa), ~p"/salons/#{room.id}")
    assert has_element?(view, "#liste-salons")
    assert has_element?(view, "#liste-prives")

    render_click(view, "liste", %{"liste" => "prives"})
    assert_push_event(view, "kora:listes", %{salons: true, prives: false})
    refute has_element?(view, "#liste-prives")

    # Ce que le navigateur a gardé s'applique, même dans un salon ouvert :
    # les salons pliés, les messages privés remontent en haut.
    render_hook(view, "listes-memorisees", %{"salons" => false, "prives" => true})
    refute has_element?(view, "#liste-salons")
    assert has_element?(view, "#liste-prives")
  end

  test "bloqué, on ne peut plus écrire, et l'écran dit pourquoi", %{
    awa: awa,
    ben: ben,
    room: room
  } do
    say(ben, room, "Bonjour")
    say(awa, room, "Salut")
    {:ok, direct} = Direct.ouvrir(awa, ben)

    {:ok, ben_view, _} = live(conn_for(ben), ~p"/salons/#{room.id}")
    render_click(ben_view, "profile", %{"id" => awa.id})
    render_click(ben_view, "bloquer", %{"id" => awa.id})
    assert render(ben_view) =~ "Recevoir à nouveau ses messages privés"

    {:ok, view, html} = live(conn_for(awa), ~p"/salons/#{direct.id}")
    assert html =~ "ne reçoit plus vos messages privés"
    refute has_element?(view, "#composer")
  end

  test "l'équipe épingle, tout le salon voit le message en haut, un membre ne le peut pas", %{
    awa: awa,
    admin: admin,
    room: room
  } do
    Messaging.sync_managed_rooms(admin, [])
    message = say(admin, room, "Les **règles** du salon")
    {:ok, view, _} = live(conn_for(awa), ~p"/salons/#{room.id}")
    {:ok, admin_view, _} = live(conn_for(admin), ~p"/salons/#{room.id}")

    # Le membre n'a pas l'action, et l'événement forcé ne fait rien.
    refute render(view) =~ "Épingler en haut du salon"
    render_click(view, "epingler", %{"id" => message.id})
    refute render(view) =~ "Épinglé"

    assert render(admin_view) =~ "Épingler en haut du salon"
    render_click(admin_view, "epingler", %{"id" => message.id})
    assert render(view) =~ "Épinglé"

    render_click(admin_view, "desepingler", %{})
    refute render(view) =~ "Épinglé"
  end

  test "qui se retire des messages privés le règle lui-même", %{ben: ben} do
    {:ok, view, _} = live(conn_for(ben), ~p"/reglages")
    assert render(view) =~ "Recevoir des messages privés des autres membres"

    view
    |> form("#reglages", reglages: %{accepts_direct_messages: "false"})
    |> render_submit()

    refute Kora.Repo.reload!(ben).accepts_direct_messages
  end

  test "le récapitulatif nomme la conversation par la personne qui écrit", %{
    awa: awa,
    ben: ben,
    room: room
  } do
    say(ben, room, "Bonjour")
    {:ok, direct} = Direct.ouvrir(awa, ben)
    say(awa, direct, "Un secret")

    assert [{%{name: "Message privé de Awa Diallo"}, 1, 0, 0}] =
             ben
             |> Messaging.digest_for()
             |> Enum.filter(fn {r, _, _, _} -> r.id == direct.id end)
  end
end
