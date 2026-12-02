defmodule KoraWeb.ModerateursLiveTest do
  @moduledoc """
  D037 à l'écran : la description tenue par l'hôte, le modérateur dans son
  salon (badge, menu, refus côté serveur), le teint des émojis.
  """
  use KoraWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Kora.Fixtures

  alias Kora.{Accounts, Messaging, Repo}
  alias Kora.Messaging.Room

  setup do
    Application.put_env(:kora, :leaving_grace_days, 0)

    on_exit(fn ->
      Application.delete_env(:kora, :leaving_grace_days)
      Application.delete_env(:kora, :default_skin_tone)
      Application.delete_env(:kora, :host_name)
    end)

    %{account: account_fixture()}
  end

  defp salon(cle, extra \\ %{}),
    do: Map.merge(%{"key" => cle, "name" => "Lyon #{cle}", "position" => 10}, extra)

  defp entrer(account, sub, rooms, extra \\ %{}) do
    {:ok, user} =
      Accounts.enter_from_application(
        account,
        sso_claims(
          Map.merge(%{"sub" => sub, "email" => "#{sub}@exemple.com", "rooms" => rooms}, extra)
        )
      )

    user
  end

  defp salon_par_cle(account, cle), do: Repo.get_by!(Room, account_id: account.id, key: cle)

  defp page(user), do: build_conn() |> Map.put(:host, "club.lvh.me") |> sign_in(user)

  defp ecrire(user, room, body) do
    {:ok, m} =
      Messaging.create_message(user, room, %{
        "body" => body,
        "client_message_id" => Ecto.UUID.generate()
      })

    m
  end

  test "la description de l'hôte se lit, ne se modifie pas, même par l'équipe", %{
    account: account
  } do
    Application.put_env(:kora, :host_name, "Kwemou")
    admin = entrer(account, "admin", [], %{"admin" => true})
    entrer(account, "awa", [salon("r:1", %{"description" => "<b>Pique-nique</b>"})])
    room = salon_par_cle(account, "r:1")

    {:ok, view, html} = live(page(admin), ~p"/salons/#{room.id}")
    # Texte brut : échappé, jamais lu comme du HTML.
    assert html =~ "&lt;b&gt;Pique-nique&lt;/b&gt;"
    refute html =~ "<b>Pique-nique</b>"

    html = view |> element("button[phx-click=panel]") |> render_click()
    assert html =~ "Description tenue par Kwemou"
    refute has_element?(view, "#description-salon")

    # Un client qui envoie quand même l'événement : refusé par le serveur.
    render_submit(view, "save-description", %{"description" => "Piratée"})
    assert salon_par_cle(account, "r:1").description == "<b>Pique-nique</b>"
  end

  test "le modérateur : badge, menu de modération dans son salon, pas sur l'équipe", %{
    account: account
  } do
    admin = entrer(account, "admin", [], %{"admin" => true})
    orga = entrer(account, "orga", [salon("r:1", %{"moderator" => true}), salon("r:2")])
    awa = entrer(account, "awa", [salon("r:1"), salon("r:2")])
    r1 = salon_par_cle(account, "r:1")
    r2 = salon_par_cle(account, "r:2")

    de_awa = ecrire(awa, r1, "Bonjour")
    de_l_equipe = ecrire(admin, r1, "Bienvenue")
    ecrire(orga, r1, "Je modère")
    ailleurs = ecrire(awa, r2, "Ailleurs")

    # Les autres voient son badge dans ce salon.
    {:ok, awa_view, _} = live(page(awa), ~p"/salons/#{r1.id}")
    assert awa_view |> element("#messages") |> render() =~ "modérateur"
    refute has_element?(awa_view, "#actions-#{de_awa.id} button[aria-label='Marquer traité']")

    {:ok, view, _} = live(page(orga), ~p"/salons/#{r1.id}")
    assert has_element?(view, "#actions-#{de_awa.id} button[aria-label='Supprimer']")
    assert has_element?(view, "#actions-#{de_awa.id} button[aria-label='Marquer traité']")
    refute has_element?(view, "#actions-#{de_l_equipe.id} button[aria-label='Supprimer']")

    html = view |> element("button[phx-click=panel]") |> render_click()
    assert html =~ "Tous les membres du salon"
    assert html =~ awa.name

    view |> element("#actions-#{de_awa.id} button[aria-label='Supprimer']") |> render_click()
    view |> element("[role=alertdialog] button", "Supprimer") |> render_click()
    refute Repo.reload!(de_awa).active

    # Forcé depuis le client : refusé pour l'équipe et pour un autre salon.
    render_click(view, "ask-delete", %{"id" => de_l_equipe.id})
    assert render_click(view, "confirm-delete", %{}) =~ "Ce message ne peut pas être supprimé."
    assert Repo.reload!(de_l_equipe).active

    render_click(view, "ask-delete", %{"id" => ailleurs.id})
    render_click(view, "confirm-delete", %{})
    assert Repo.reload!(ailleurs).active

    {:ok, r2_view, _} = live(page(orga), ~p"/salons/#{r2.id}")
    refute has_element?(r2_view, "#actions-#{ailleurs.id} button[aria-label='Supprimer']")
  end

  test "le badge et la description de l'hôte dans la langue du membre", %{account: account} do
    Application.put_env(:kora, :host_name, "Kwemou")
    entrer(account, "orga", [salon("r:1", %{"moderator" => true, "description" => "Parc"})])

    awa =
      entrer(account, "awa", [salon("r:1", %{"description" => "Parc"})], %{"lang" => "en"})

    room = salon_par_cle(account, "r:1")
    {:ok, view, _} = live(page(awa), ~p"/salons/#{room.id}")
    html = view |> element("button[phx-click=panel]") |> render_click()
    assert html =~ "Description managed by Kwemou"
    assert html =~ "moderator"
  end

  test "les émojis au teint de l'instance, puis au choix du membre", %{account: account} do
    awa = user_fixture(account)
    room = room_of(awa)
    message = ecrire(awa, room, "Bonjour")

    {:ok, view, _} = live(page(awa), ~p"/salons/#{room.id}")
    assert view |> element("#actions-#{message.id}") |> render() =~ "👍"
    refute view |> element("#actions-#{message.id}") |> render() =~ "👍🏾"
    refute has_element?(view, "#teint-emojis")

    Application.put_env(:kora, :default_skin_tone, "medium_dark")
    {:ok, view, _} = live(page(awa), ~p"/salons/#{room.id}")
    assert view |> element("#actions-#{message.id}") |> render() =~ "👍🏾"
    assert view |> element("#selecteur-emoji") |> render() =~ "💪🏾"
    assert view |> element("#selecteur-emoji") |> render() =~ "🔥"

    {:ok, reglages, _} = live(page(awa), ~p"/reglages")
    assert has_element?(reglages, "#teint-emojis")

    reglages
    |> form("#reglages", reglages: %{skin_tone: "dark"})
    |> render_submit()

    assert Repo.reload!(awa).skin_tone == "dark"
    {:ok, view, _} = live(page(awa), ~p"/salons/#{room.id}")
    assert view |> element("#actions-#{message.id}") |> render() =~ "👍🏿"
  end
end
