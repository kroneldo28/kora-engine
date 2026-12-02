defmodule Kora.MessagesPrivesTest do
  @moduledoc """
  Messages privés, bienvenue, épingle et visibilité de l'équipe (D030).

  Le point qui compte le plus : **l'équipe n'entre pas dans une conversation
  privée** — ni par la règle « les administrateurs sont dans tous les salons »,
  ni par les statistiques, ni par la diffusion en direct.
  """
  use Kora.DataCase, async: false

  import Ecto.Query
  import Kora.Fixtures

  alias Kora.{Bienvenue, Direct, Messaging, Repo, Stats}
  alias Kora.Messaging.{Membership, Room}

  setup do
    account = account_fixture()
    awa = user_fixture(account, %{"name" => "Awa Diallo"})
    ben = user_fixture(account, %{"name" => "Ben Martin"})
    admin = admin_fixture(account)
    %{account: account, awa: awa, ben: ben, admin: admin}
  end

  # Ben devient visible pour Awa en écrivant dans un salon qu'ils partagent (D015).
  defp ecrit_dans_un_salon(user) do
    {:ok, _} = envoyer(user, room_of(user), "Bonjour")
  end

  defp envoyer(de, room, texte),
    do:
      Messaging.create_message(de, room, %{
        "body" => texte,
        "client_message_id" => Ecto.UUID.generate()
      })

  describe "qui écrit à qui" do
    test "on n'écrit pas à un membre qu'on ne voit pas (D015)", %{awa: awa, ben: ben} do
      assert Direct.peut_ecrire(awa, ben) == {:error, :invisible}
      ecrit_dans_un_salon(ben)
      assert Direct.peut_ecrire(awa, ben) == :ok
    end

    test "on écrit toujours à l'équipe, et l'équipe à tout le monde", %{awa: awa, admin: admin} do
      assert Direct.peut_ecrire(awa, admin) == :ok
      assert Direct.peut_ecrire(admin, awa) == :ok
    end

    test "qui refuse les messages privés ne reçoit que ceux de l'équipe", %{
      awa: awa,
      ben: ben,
      admin: admin
    } do
      ecrit_dans_un_salon(ben)
      {:ok, ben} = Kora.Accounts.update_settings(ben, %{"accepts_direct_messages" => "false"})
      assert Direct.peut_ecrire(awa, ben) == {:error, :refuse}
      assert Direct.peut_ecrire(admin, ben) == :ok
      # Et il n'en ouvre pas avec les membres : on ne lui répondrait pas.
      ecrit_dans_un_salon(awa)
      assert Direct.peut_ecrire(ben, awa) == {:error, :vous_refusez}
    end

    test "un blocage coupe la conversation dans les deux sens, même déjà ouverte", %{
      awa: awa,
      ben: ben
    } do
      ecrit_dans_un_salon(ben)
      ecrit_dans_un_salon(awa)
      {:ok, room} = Direct.ouvrir(awa, ben)
      assert {:ok, _} = envoyer(awa, room, "Bonjour Ben")

      :ok = Direct.bloquer(ben, awa)
      assert {:error, {:direct_refuse, :bloque}} = envoyer(awa, room, "Encore moi")
      assert {:error, {:direct_refuse, :vous_bloquez}} = envoyer(ben, room, "Non")

      :ok = Direct.debloquer(ben, awa)
      assert {:ok, _} = envoyer(awa, room, "Rebonjour")
    end

    test "l'équipe ne se bloque pas", %{awa: awa, admin: admin} do
      assert Direct.bloquer(awa, admin) == {:error, :equipe}
    end
  end

  describe "l'équipe n'entre pas dans une conversation privée" do
    setup %{awa: awa, ben: ben} do
      ecrit_dans_un_salon(ben)
      {:ok, room} = Direct.ouvrir(awa, ben)
      {:ok, message} = envoyer(awa, room, "Entre nous")
      %{room: room, message: message}
    end

    test "ni à son arrivée, ni quand les salons se recalculent", %{admin: admin, room: room} do
      Messaging.sync_managed_rooms(admin, [])

      refute Repo.exists?(
               from m in Membership, where: m.room_id == ^room.id and m.user_id == ^admin.id
             )

      assert Messaging.get_room(admin, room.id) == nil
    end

    test "elle ne supprime ni ne lit un message privé", %{admin: admin, message: message} do
      assert Messaging.delete_message(admin, message.id) == {:error, :not_found}
      assert Messaging.get_visible_message(admin, message.id) == nil
    end

    test "les statistiques et le podium ne les comptent pas", %{account: account, room: room} do
      refute Enum.any?(Stats.rooms(account), &(&1.room.id == room.id))
      # Seul le message de Ben dans un salon compte.
      assert Stats.overview(account).messages_week == 1
    end

    test "un tiers ne voit même pas passer le message", %{account: account, awa: awa, room: room} do
      # Abonné à la communauté, comme la page de n'importe quel membre.
      Messaging.subscribe(account)
      {:ok, _} = envoyer(awa, room, "Toujours entre nous")
      refute_receive {:message_created, _}, 100
    end

    test "les deux personnes, elles, le reçoivent sur leur fil", %{awa: awa, ben: ben, room: room} do
      Messaging.subscribe_membre(ben)
      {:ok, message} = envoyer(awa, room, "Pour toi")
      assert_receive {:message_created, %{id: id}} when id == message.id
    end

    test "chacun la voit sous le nom de l'autre", %{awa: awa, ben: ben, room: room} do
      assert %Room{name: "Ben Martin"} = Enum.find(Messaging.list_rooms(awa), &(&1.id == room.id))
      assert %Room{name: "Awa Diallo"} = Enum.find(Messaging.list_rooms(ben), &(&1.id == room.id))
    end
  end

  describe "l'équipe se voit partout (D030)" do
    test "elle se nomme dès le premier message, sans avoir écrit", %{awa: awa, admin: admin} do
      Messaging.sync_managed_rooms(admin, [])
      salon = room_of(awa)
      assert admin.id in Enum.map(Messaging.nommables(salon), & &1.id)
      assert admin.id in Enum.map(Messaging.room_participants(salon, awa), & &1.id)
    end

    test "un membre silencieux, lui, reste invisible (D015)", %{awa: awa, ben: ben} do
      refute ben.id in Enum.map(Messaging.nommables(room_of(awa)), & &1.id)
    end
  end

  describe "le message épinglé" do
    test "l'équipe épingle, un message en remplace un autre, rien ne reste d'un message supprimé",
         %{awa: awa, admin: admin} do
      Messaging.sync_managed_rooms(admin, [])
      salon = room_of(awa)
      {:ok, premier} = envoyer(admin, salon, "Bienvenue à tous")
      {:ok, second} = envoyer(admin, salon, "Les règles du salon")

      assert {:ok, _} = Messaging.epingler(admin, premier.id)
      assert {:ok, room} = Messaging.epingler(admin, second.id)
      assert Messaging.message_epingle(room).id == second.id

      {:ok, _} = Messaging.delete_message(admin, second.id)
      assert Messaging.message_epingle(Repo.reload!(room)) == nil
    end

    test "un membre n'épingle pas", %{awa: awa} do
      {:ok, message} = envoyer(awa, room_of(awa), "Moi aussi")
      assert Messaging.epingler(awa, message.id) == {:error, :forbidden}
    end
  end

  describe "le message de bienvenue" do
    setup %{admin: admin} do
      Application.put_env(:kora, :bienvenue_de, admin.email_address)
      on_exit(fn -> Application.delete_env(:kora, :bienvenue_de) end)
    end

    test "part une fois, en message privé, dans la langue du membre", %{awa: awa, admin: admin} do
      assert Bienvenue.envoyer(awa) == :ok
      assert Bienvenue.envoyer(awa) == :deja

      room = Repo.get_by!(Room, key: Direct.cle(admin, awa))
      [message] = Messaging.list_messages(room)
      assert message.creator_id == admin.id
      assert message.body =~ "Bonjour Awa"
    end

    test "ne part ni à l'équipe, ni sans expéditeur", %{awa: awa, admin: admin} do
      assert Bienvenue.envoyer(admin) == :non
      Application.delete_env(:kora, :bienvenue_de)
      assert Bienvenue.envoyer(awa) == {:error, :sans_expediteur}
      assert Repo.reload!(awa).welcomed_at == nil
    end
  end
end
