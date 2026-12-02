defmodule KoraWeb.RoomLiveTest do
  use KoraWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Kora.Fixtures

  setup %{conn: conn} do
    account = account_fixture()
    user = user_fixture(account, %{"name" => "Awa"})
    conn = %{conn | host: "club.lvh.me"} |> sign_in(user)
    %{account: account, user: user, room: room_of(user), conn: conn}
  end

  defp conn_for(user, host \\ "club.lvh.me"),
    do: build_conn() |> Map.put(:host, host) |> sign_in(user)

  test "on a computer the first room opens; on a phone /salons is the list", %{
    conn: conn,
    room: room
  } do
    {:ok, view, html} = live(conn, ~p"/salons")
    assert html =~ room.name
    render_hook(view, "open-first", %{})
    assert_patch(view, ~p"/salons/#{room.id}")
  end

  test "a message sent appears, for the others too", %{conn: conn, account: account, room: room} do
    {:ok, view, _html} = live(conn, ~p"/salons/#{room.id}")

    other = user_fixture(account, %{"name" => "Paul"})
    {:ok, other_view, _} = live(conn_for(other), ~p"/salons/#{room.id}")

    view
    |> form("#composer", message: %{body: "Bonjour https://patrimoware.com"})
    |> render_submit()

    assert render(view) =~ "Bonjour"
    html = render(other_view)
    assert html =~ "Bonjour"
    assert html =~ ~s(href="https://patrimoware.com")
  end

  test "a message elsewhere marks its room as new", %{conn: conn, account: account, user: user} do
    [first, second] = Kora.Messaging.list_rooms(user)
    {:ok, view, _} = live(conn, ~p"/salons/#{first.id}")

    other = user_fixture(account)

    {:ok, _} =
      Kora.Messaging.create_message(other, second, %{
        "body" => "Ailleurs",
        "client_message_id" => Ecto.UUID.generate()
      })

    assert render(view) =~ "nouveau"
  end

  test "an HTML message stays text", %{conn: conn, room: room} do
    {:ok, view, _} = live(conn, ~p"/salons/#{room.id}")
    view |> form("#composer", message: %{body: "<script>alert(1)</script>"}) |> render_submit()
    html = render(view)
    refute html =~ "<script>alert(1)"
    assert html =~ "&lt;script&gt;"
  end

  test "another community's room is out of reach", %{conn: conn} do
    stranger_room = account_fixture("autre") |> user_fixture() |> room_of()

    assert {:error, {:live_redirect, %{to: "/salons"}}} =
             live(conn, ~p"/salons/#{stranger_room.id}")
  end

  test "an image joins a message and is served to members only", %{conn: conn, room: room} do
    {:ok, view, _} = live(conn, ~p"/salons/#{room.id}")

    image =
      file_input(view, "#composer", :images, [
        %{name: "capture.png", content: png_bytes(), type: "image/png"}
      ])

    render_upload(image, "capture.png")
    view |> form("#composer", message: %{body: ""}) |> render_submit()

    [attachment] = Kora.Repo.all(Kora.Messaging.Attachment)
    assert render(view) =~ ~p"/pieces/#{attachment.id}"
    assert response(get(conn, ~p"/pieces/#{attachment.id}"), 200) == png_bytes()

    stranger = account_fixture("autre") |> user_fixture()
    assert response(get(conn_for(stranger, "autre.lvh.me"), ~p"/pieces/#{attachment.id}"), 404)
  end

  test "reacting, replying and editing from the room", %{conn: conn, room: room} do
    {:ok, view, _} = live(conn, ~p"/salons/#{room.id}")
    view |> form("#composer", message: %{body: "Premier message"}) |> render_submit()
    [message] = Kora.Messaging.list_messages(room)

    view |> element("#actions-#{message.id} button", "👍") |> render_click()
    assert render(view) =~ ~s(aria-label="👍 1, Awa")

    view |> element("#actions-#{message.id} button[aria-label='Répondre']") |> render_click()
    assert render(view) =~ "Réponse à Awa"
    view |> form("#composer", message: %{body: "Je me réponds"}) |> render_submit()
    refute render(view) =~ "Réponse à Awa"

    view |> element("#actions-#{message.id} button[aria-label='Modifier']") |> render_click()
    view |> form("#composer", message: %{body: "Premier message, corrigé"}) |> render_submit()
    html = render(view)
    assert html =~ "Premier message, corrigé"
    assert html =~ "modifié"
  end

  test "the room panel: who is here, messages, gallery — never a list of members", %{
    conn: conn,
    room: room,
    account: account
  } do
    user_fixture(account, %{"name" => "Paul"})
    {:ok, view, _} = live(conn, ~p"/salons/#{room.id}")
    html = view |> element("button[phx-click=panel]") |> render_click()
    assert html =~ "En ligne"
    # The reader is always there, to open their own card (D018).
    assert html =~ "(vous)"
    refute html =~ "Paul"
    assert html =~ "Aucune image pour l"
  end

  test "someone who wrote in the room shows among its participants", %{
    conn: conn,
    room: room,
    account: account
  } do
    paul = user_fixture(account, %{"name" => "Paul"})
    say(paul, room, "Bonjour")
    {:ok, view, _} = live(conn, ~p"/salons/#{room.id}")
    html = view |> element("button[phx-click=panel]") |> render_click()
    assert html =~ "Participants"
    assert html =~ "Paul"
  end

  test "a message arriving while the tab is hidden stays unread until it is seen", %{
    conn: conn,
    room: room,
    user: user,
    account: account
  } do
    {:ok, view, _} = live(conn, ~p"/salons/#{room.id}")
    view |> element("#fil") |> render_hook("vu", %{"visible" => false})

    paul = user_fixture(account, %{"name" => "Paul"})
    say(paul, room, "Tu es là ?")
    render(view)
    assert unread?(user, room)

    view |> element("#fil") |> render_hook("vu", %{"visible" => true})
    refute unread?(user, room)
  end

  test "a message arriving in view is read", %{
    conn: conn,
    room: room,
    user: user,
    account: account
  } do
    {:ok, view, _} = live(conn, ~p"/salons/#{room.id}")
    say(user_fixture(account, %{"name" => "Paul"}), room, "Coucou")
    render(view)
    refute unread?(user, room)
  end

  test "deleting asks inside the club, and cancelling keeps the message", %{
    conn: conn,
    room: room,
    user: user
  } do
    message = say(user, room, "À effacer")
    {:ok, view, _} = live(conn, ~p"/salons/#{room.id}")

    html =
      view |> element("#actions-#{message.id} button[aria-label='Supprimer']") |> render_click()

    assert html =~ "Supprimer ce message ?"
    refute html =~ "data-confirm"

    html = view |> element("[role=alertdialog] button", "Annuler") |> render_click()
    refute html =~ "Supprimer ce message ?"
    assert html =~ "À effacer"

    view |> element("#actions-#{message.id} button[aria-label='Supprimer']") |> render_click()
    view |> element("[role=alertdialog] button", "Supprimer") |> render_click()
    refute render(view) =~ "À effacer"
  end

  defp say(user, room, body) do
    {:ok, message} =
      Kora.Messaging.create_message(user, room, %{
        "body" => body,
        "client_message_id" => Ecto.UUID.generate()
      })

    message
  end

  defp unread?(user, room),
    do:
      user |> Kora.Messaging.list_rooms() |> Enum.find(&(&1.id == room.id)) |> Map.fetch!(:unread)

  test "a member's card shows their bio", %{conn: conn, room: room, account: account} do
    paul = user_fixture(account, %{"name" => "Paul"})

    paul
    |> Ecto.Changeset.change(bio: "Investisseur à Leipzig depuis 2019")
    |> Kora.Repo.update!()

    {:ok, _} =
      Kora.Messaging.create_message(paul, room, %{
        "body" => "Salut",
        "client_message_id" => Ecto.UUID.generate()
      })

    {:ok, view, _} = live(conn, ~p"/salons/#{room.id}")
    html = view |> element("button", "Paul") |> render_click()
    assert html =~ "Investisseur à Leipzig depuis 2019"
  end

  test "un clic sur une mention ouvre la fiche du membre nommé (D027)", %{
    conn: conn,
    room: room,
    account: account,
    user: user
  } do
    paul = user_fixture(account, %{"name" => "Paul"})
    paul |> Ecto.Changeset.change(bio: "Bailleur à Dresde") |> Kora.Repo.update!()

    for {auteur, texte} <- [{paul, "Bonjour"}, {user, "Merci @Paul pour l'info"}] do
      {:ok, _} =
        Kora.Messaging.create_message(auteur, room, %{
          "body" => texte,
          "client_message_id" => Ecto.UUID.generate()
        })
    end

    {:ok, view, _} = live(conn, ~p"/salons/#{room.id}")
    html = view |> element("button", "@Paul") |> render_click()
    assert html =~ "Bailleur à Dresde"
  end

  test "le nombre de membres d'un salon : l'équipe le voit, pas encore les membres (D029)", %{
    conn: conn,
    room: room,
    account: account
  } do
    _silencieux = user_fixture(account, %{"name" => "Silencieux"})

    {:ok, view, _} = live(conn, ~p"/salons/#{room.id}")
    html = view |> element("button[phx-click=panel]") |> render_click()
    refute html =~ "silencieux compris"

    admin = admin_fixture(account)
    Kora.Messaging.sync_managed_rooms(admin, [])
    {:ok, view, _} = live(conn_for(admin), ~p"/salons/#{room.id}")
    html = view |> element("button[phx-click=panel]") |> render_click()
    assert html =~ "silencieux compris"
    assert html =~ "dont 1 de l"
  end

  test "le réglage ouvre le nombre de membres aux membres quand le club est assez grand (D029)",
       %{
         conn: conn,
         room: room
       } do
    Application.put_env(:kora, :effectif_visible_a_partir_de, 1)
    on_exit(fn -> Application.put_env(:kora, :effectif_visible_a_partir_de, nil) end)

    {:ok, view, _} = live(conn, ~p"/salons/#{room.id}")
    html = view |> element("button[phx-click=panel]") |> render_click()
    assert html =~ "silencieux compris"
  end

  test "only the team writes in « Annonces »", %{conn: conn, account: account} do
    {:ok, annonces} = Kora.Messaging.create_room(account, %{name: "Annonces", position: 0})
    annonces |> Ecto.Changeset.change(admins_only: true) |> Kora.Repo.update!()
    {:ok, _view, html} = live(conn, ~p"/salons/#{annonces.id}")
    assert html =~ "seule l"
    refute html =~ ~s(id="composer")
  end
end
