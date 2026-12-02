defmodule KoraWeb.SalonsArchivesLiveTest do
  @moduledoc "Un salon archivé à l'écran (D034) : le bandeau, pas de saisie, l'API des non-lus."
  use KoraWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Kora.Fixtures

  alias Kora.{Accounts, Messaging, Repo, Sso}
  alias Kora.Messaging.Room

  @secret "secret-de-test-assez-long-pour-hmac"

  setup do
    Application.put_env(:kora, :sso_secret, @secret)

    on_exit(fn ->
      Application.put_env(:kora, :sso_secret, nil)
      Application.delete_env(:kora, :wording)
      Application.delete_env(:kora, :archive_readable_days)
    end)

    account = account_fixture()
    %{account: account}
  end

  defp entrer(account, sub, archived) do
    rooms = [
      %{"key" => "rencontre:a", "name" => "Lyon", "position" => 10, "archived" => archived}
    ]

    {:ok, user} =
      Accounts.enter_from_application(
        account,
        sso_claims(%{"sub" => sub, "email" => "#{sub}@exemple.com", "rooms" => rooms})
      )

    {user, Repo.get_by!(Room, account_id: account.id, key: "rencontre:a")}
  end

  defp page(user),
    do: build_conn() |> Map.put(:host, "club.lvh.me") |> sign_in(user)

  test "le bandeau, avec le mot de l'instance, et plus de zone de saisie", %{account: account} do
    Application.put_env(:kora, :wording, room: "kibaraza", rooms: "kibarazas")
    {awa, room} = entrer(account, "awa", false)

    {:ok, _} =
      Messaging.create_message(awa, room, %{
        "body" => "Bonjour à tous",
        "client_message_id" => Ecto.UUID.generate()
      })

    {awa, room} = entrer(account, "awa", true)

    {:ok, view, html} = live(page(awa), ~p"/salons/#{room.id}")
    assert html =~ "Bonjour à tous"

    assert view |> element("#bandeau-archive") |> render() =~
             "Ce kibaraza est archivé : vous pouvez relire les messages, mais plus en écrire."

    refute has_element?(view, "#composer")
    refute has_element?(view, "[data-menu]")
  end

  test "un salon normal n'a ni bandeau ni restriction", %{account: account} do
    {awa, room} = entrer(account, "awa", false)
    {:ok, view, _} = live(page(awa), ~p"/salons/#{room.id}")
    refute has_element?(view, "#bandeau-archive")
    assert has_element?(view, "#composer")
  end

  test "le bandeau dans la langue du membre", %{account: account} do
    Application.put_env(:kora, :wording, room: "kibaraza", rooms: "kibarazas")
    {awa, room} = entrer(account, "awa", true)
    awa = awa |> Ecto.Changeset.change(lang: "en") |> Repo.update!()

    {:ok, view, _} = live(page(awa), ~p"/salons/#{room.id}")

    assert view |> element("#bandeau-archive") |> render() =~
             "This kibaraza is archived: you can still read the messages, but no longer write in it."
  end

  test "archivé pendant que la page est ouverte : l'envoi est refusé", %{account: account} do
    {awa, room} = entrer(account, "awa", false)
    {:ok, view, _} = live(page(awa), ~p"/salons/#{room.id}")
    entrer(account, "awa", true)

    view |> form("#composer", message: %{body: "Trop tard"}) |> render_submit()

    refute render(view) =~ "Trop tard"
    assert has_element?(view, "#bandeau-archive")
    refute has_element?(view, "#composer")
    assert Messaging.list_messages(room) == []
  end

  test "l'API des non-lus ne compte pas un salon archivé", %{account: account} do
    {awa, room} = entrer(account, "awa", false)
    paul = user_fixture(account)

    {:ok, _} =
      Messaging.create_message(paul, room, %{
        "body" => "Du nouveau",
        "client_message_id" => Ecto.UUID.generate()
      })

    token = fn ->
      %{
        "v" => 1,
        "aud" => "unread",
        "sub" => "awa",
        "exp" => System.os_time(:second) + 60,
        "jti" => Ecto.UUID.generate()
      }
      |> Sso.encode(@secret)
    end

    non_lus = fn ->
      build_conn()
      |> Map.put(:host, "club.lvh.me")
      |> post(~p"/api/non-lus", %{"token" => token.()})
      |> json_response(200)
      |> Map.fetch!("rooms")
    end

    assert non_lus.() == 1
    assert awa.external_id == "awa"
    entrer(account, "awa", true)
    assert non_lus.() == 0
  end

  test "dans un salon archivé, l'équipe garde la suppression, rien d'autre", %{account: account} do
    admin = admin_fixture(account)
    {awa, room} = entrer(account, "awa", false)

    {:ok, message} =
      Messaging.create_message(awa, room, %{
        "body" => "Contenu signalé",
        "client_message_id" => Ecto.UUID.generate()
      })

    entrer(account, "awa", true)

    {:ok, view, _} = live(page(admin), ~p"/salons/#{room.id}")
    assert has_element?(view, ~s([phx-click="ask-delete"][phx-value-id="#{message.id}"]))
    refute has_element?(view, ~s([phx-click="react"]))
    refute has_element?(view, ~s([phx-click="reply"]))
    refute has_element?(view, ~s([phx-click="epingler"]))

    render_click(view, "ask-delete", %{"id" => message.id})
    render_click(view, "confirm-delete", %{})
    refute Kora.Repo.get!(Kora.Messaging.Message, message.id).active

    {:ok, membre_view, _} = live(page(awa), ~p"/salons/#{room.id}")
    refute has_element?(membre_view, "[data-menu]")
  end

  test "un salon retiré n'est plus accessible, ni par la page, ni par /sso, ni par l'API", %{
    account: account
  } do
    {awa, room} = entrer(account, "awa", false)

    {:ok, _} =
      Messaging.create_message(user_fixture(account), room, %{
        "body" => "Souvenir de Lyon",
        "client_message_id" => Ecto.UUID.generate()
      })

    entrer(account, "awa", true)
    Application.put_env(:kora, :archive_readable_days, 730)
    Messaging.housekeeping(DateTime.add(DateTime.utc_now(), 731, :day))

    {:ok, view, _} = live(page(awa), ~p"/salons")
    refute render(view) =~ "Lyon"

    assert {:error, {:live_redirect, %{to: "/salons"}}} = live(page(awa), ~p"/salons/#{room.id}")

    # Un laissez-passer qui cite encore le salon ne le rouvre pas.
    token =
      sso_claims(%{
        "sub" => "awa",
        "email" => "awa@exemple.com",
        "rooms" => [%{"key" => "rencontre:a", "name" => "Lyon", "archived" => true}]
      })
      |> Sso.encode(@secret)

    conn =
      build_conn()
      |> Map.put(:host, "club.lvh.me")
      |> post(~p"/sso", %{"token" => token, "salon" => "rencontre:a"})

    assert redirected_to(conn) == ~p"/salons"

    api =
      %{
        "v" => 1,
        "aud" => "unread",
        "sub" => "awa",
        "exp" => System.os_time(:second) + 60,
        "jti" => Ecto.UUID.generate()
      }
      |> Sso.encode(@secret)

    assert build_conn()
           |> Map.put(:host, "club.lvh.me")
           |> post(~p"/api/non-lus", %{"token" => api})
           |> json_response(200)
           |> Map.fetch!("rooms") == 0
  end
end
