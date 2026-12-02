defmodule Kora.NomsCourtsTest do
  @moduledoc """
  D042 : le nom court donné par l'hôte (claim `short_name`), celui que la
  mention insère — « @Awa » plutôt que « @Awa · Famille Diallo » —, et
  les homonymes d'un même salon.
  """
  use KoraWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Kora.Fixtures

  alias Kora.{Accounts, Messaging, Repo}

  setup %{conn: conn} do
    Application.put_env(:kora, :leaving_grace_days, 0)
    on_exit(fn -> Application.delete_env(:kora, :leaving_grace_days) end)
    %{account: account_fixture(), conn: %{conn | host: "club.lvh.me"}}
  end

  defp entrer(account, extra) do
    {:ok, user} = Accounts.enter_from_application(account, sso_claims(extra))
    user
  end

  defp membre(account, nom, court) do
    account
    |> user_fixture(%{"name" => nom})
    |> Ecto.Changeset.change(short_name: court)
    |> Repo.update!()
  end

  defp poster(user, room, body) do
    Messaging.create_message(user, room, %{
      "body" => body,
      "client_message_id" => Ecto.UUID.generate()
    })
  end

  describe "le claim « short_name »" do
    test "est enregistré, nettoyé comme un texte brut", %{account: account} do
      assert entrer(account, %{"short_name" => "Awa"}).short_name == "Awa"
      assert entrer(account, %{"short_name" => "  Awa\n\tKossi  "}).short_name == "Awa Kossi"
    end

    test "coupé à 40 caractères", %{account: account} do
      user = entrer(account, %{"short_name" => String.duplicate("a", 39) <> " bcdef"})
      assert user.short_name == String.duplicate("a", 39)

      assert String.length(
               entrer(account, %{"short_name" => String.duplicate("é", 60)}).short_name
             ) == 40
    end

    test "absent, vide, avec un « @ » ou d'un autre type : pas de nom court, celui d'avant s'efface",
         %{account: account} do
      for valeur <- [:absent, nil, "", "   ", "\n", "ay@le", 42, %{"x" => 1}] do
        entrer(account, %{"short_name" => "Awa"})
        extra = if valeur == :absent, do: %{}, else: %{"short_name" => valeur}
        assert is_nil(entrer(account, extra).short_name), inspect(valeur)
      end
    end

    test "la synchronisation l'applique aussi", %{account: account} do
      {:ok, user} =
        Accounts.sync_from_application(account, sso_claims(%{"short_name" => "Awa"}))

      assert user.short_name == "Awa"
    end

    test "l'effacement du membre le retire", %{account: account} do
      entrer(account, %{"short_name" => "Awa"})
      {:ok, user} = Accounts.erase_from_application(account, "profil-1")
      assert is_nil(user.short_name)
    end
  end

  describe "les mentions" do
    setup %{account: account} do
      auteur = membre(account, "Kofi · Famille Mensah", "Kofi")
      awa = membre(account, "Awa · Famille Diallo", "Awa")
      room = room_of(auteur)
      {:ok, _} = poster(awa, room, "Bonjour")
      %{auteur: auteur, awa: awa, room: room}
    end

    test "le nom court seul dans le salon est le texte de la mention", %{
      auteur: auteur,
      awa: awa,
      room: room
    } do
      textes = Messaging.noms_de_mention([auteur, awa])
      assert textes[awa.id] == "Awa"
      assert textes[auteur.id] == "Kofi"

      for body <- ["Merci @Awa !", "Merci @Awa · Famille Diallo !"] do
        assert [%{id: id}] = Messaging.mentionnes(body, room, auteur.id)
        assert id == awa.id
      end

      assert Messaging.mentionnes("@Awaa", room, auteur.id) == []
    end

    test "« @Awa » nomme Awa : mention enregistrée, « @ » sur son salon", %{
      auteur: auteur,
      awa: awa,
      room: room
    } do
      Messaging.mark_read(awa, room)
      {:ok, message} = poster(auteur, room, "Une question pour @Awa")
      assert [%{user_id: id}] = message.mentions
      assert id == awa.id
      assert Enum.find(Messaging.list_rooms(awa), &(&1.id == room.id)).mention_count == 1
      assert Enum.find(Messaging.list_rooms(auteur), &(&1.id == room.id)).mention_count == 0
    end

    test "deux Awa dans le salon : le nom complet, et « @Awa » ne nomme personne", %{
      account: account,
      auteur: auteur,
      awa: awa,
      room: room
    } do
      autre = membre(account, "Awa · Famille Adjo", "Awa")
      {:ok, _} = poster(autre, room, "Moi aussi")

      textes = Messaging.noms_de_mention(Messaging.nommables(room))
      assert textes[awa.id] == "Awa · Famille Diallo"
      assert textes[autre.id] == "Awa · Famille Adjo"

      assert Messaging.mentionnes("Salut @Awa", room, auteur.id) == []

      {:ok, message} = poster(auteur, room, "Pour @Awa · Famille Adjo seulement")
      assert [%{user_id: id}] = message.mentions
      assert id == autre.id
    end

    test "un nom court qui est le nom complet d'un autre membre ne s'emploie pas", %{
      account: account,
      auteur: auteur,
      awa: awa,
      room: room
    } do
      homonyme = membre(account, "awa", nil)
      {:ok, _} = poster(homonyme, room, "Présente")

      assert Messaging.noms_de_mention(Messaging.nommables(room))[awa.id] ==
               "Awa · Famille Diallo"

      assert Messaging.mentionnes("@Awa", room, auteur.id) == []
    end

    test "l'auteur compte, même s'il n'a pas encore écrit dans le salon", %{
      account: account,
      awa: awa,
      room: room
    } do
      autre = membre(account, "Awa · Famille Adjo", "Awa")
      {:ok, message} = poster(autre, room, "Bonjour @Awa")
      assert message.mentions == []

      {:ok, message} = poster(autre, room, "Bonjour @Awa · Famille Diallo")
      assert [%{user_id: id}] = message.mentions
      assert id == awa.id
    end

    test "la liste du « @ » montre le nom complet et insère le nom court", %{
      conn: conn,
      account: account,
      auteur: auteur,
      awa: awa,
      room: room
    } do
      {:ok, view, _} = live(sign_in(conn, auteur), ~p"/salons/#{room.id}")
      membres = view |> element("#composer") |> render() |> data_membres()

      assert %{"id" => awa.id, "nom" => "Awa · Famille Diallo", "mention" => "Awa"} in membres

      autre = membre(account, "Awa · Famille Adjo", "Awa")
      {:ok, _} = poster(autre, room, "Moi aussi")
      {:ok, view, _} = live(sign_in(conn, auteur), ~p"/salons/#{room.id}")
      membres = view |> element("#composer") |> render() |> data_membres()

      assert %{
               "id" => awa.id,
               "nom" => "Awa · Famille Diallo",
               "mention" => "Awa · Famille Diallo"
             } in membres
    end

    test "« @Awa » se surligne et ouvre la fiche d'Awa", %{
      conn: conn,
      auteur: auteur,
      awa: awa,
      room: room
    } do
      awa |> Ecto.Changeset.change(bio: "Maman de deux enfants") |> Repo.update!()
      {:ok, _} = poster(auteur, room, "Merci @Awa pour l'info")

      {:ok, view, _} = live(sign_in(conn, awa), ~p"/salons/#{room.id}")
      assert view |> element("button.bg-primary\\/15", "@Awa") |> has_element?()
      html = view |> element("button", "@Awa") |> render_click()
      assert html =~ "Maman de deux enfants"
    end
  end

  defp data_membres(html) do
    [json] =
      html
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-membres]")
      |> LazyHTML.attribute("data-membres")

    Jason.decode!(json)
  end
end
