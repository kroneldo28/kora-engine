defmodule Kora.SalonsArchivesTest do
  @moduledoc """
  Les salons archivés par l'hôte (D034) : le champ `archived` du laissez-passer,
  la lecture seule refusée côté serveur (sauf la modération de l'équipe), les
  non-lus, le retrait au bout du délai de lecture — sans rien effacer.
  """
  use Kora.DataCase, async: false

  import Kora.Fixtures
  alias Kora.{Accounts, Messaging, Repo, Sso, Uploads}
  alias Kora.Messaging.{Attachment, Membership, Message, Room}

  @secret "secret-de-test-assez-long-pour-hmac"

  setup do
    on_exit(fn ->
      Application.delete_env(:kora, :archive_readable_days)
      Application.delete_env(:kora, :leaving_grace_days)
    end)

    %{account: account_fixture()}
  end

  defp salon(cle, extra \\ %{}),
    do: Map.merge(%{"key" => cle, "name" => "Rencontre #{cle}", "position" => 10}, extra)

  defp entrer(account, sub, rooms) do
    {:ok, user} =
      Accounts.enter_from_application(
        account,
        sso_claims(%{"sub" => sub, "email" => "#{sub}@exemple.com", "rooms" => rooms})
      )

    user
  end

  defp salon_par_cle(account, cle), do: Repo.get_by!(Room, account_id: account.id, key: cle)

  defp ecrire(user, room, body \\ "Bonjour", attachments \\ []) do
    Messaging.create_message(
      user,
      room,
      %{"body" => body, "client_message_id" => Ecto.UUID.generate()},
      attachments
    )
  end

  defp archiver(account, user, cle) do
    entrer(account, user.external_id, [salon(cle, %{"archived" => true})])
    salon_par_cle(account, cle)
  end

  describe "le champ « archived » du laissez-passer" do
    test "un laissez-passer qui le porte est accepté", %{account: _} do
      token =
        sso_claims(%{"rooms" => [salon("rencontre:a", %{"archived" => true})]})
        |> Sso.encode(@secret)

      assert {:ok, %{"rooms" => [%{"archived" => true}]}} = Sso.verify(token, @secret)
    end

    test "le salon quitte la liste du membre et se relit depuis « en veille »", %{
      account: account
    } do
      Application.put_env(:kora, :leaving_grace_days, 0)
      awa = entrer(account, "awa", [salon("rencontre:a")])
      refute Room.archived?(salon_par_cle(account, "rencontre:a"))

      entrer(account, "awa", [salon("rencontre:a", %{"archived" => true})])
      room = salon_par_cle(account, "rencontre:a")
      assert Room.archived?(room)
      refute Enum.any?(Messaging.list_rooms(awa), &(&1.key == "rencontre:a"))
      assert Enum.any?(Messaging.archived_rooms(awa), &(&1.key == "rencontre:a"))
      assert Messaging.get_room(awa, room.id)
    end

    test "la date du premier archivage reste ; renvoyé sans le champ, il revit", %{
      account: account
    } do
      awa = entrer(account, "awa", [salon("rencontre:a", %{"archived" => true})])
      premiere = salon_par_cle(account, "rencontre:a").archived_at
      assert premiere

      Repo.update_all(from(r in Room, where: r.key == "rencontre:a"),
        set: [archived_at: DateTime.add(premiere, -3, :day)]
      )

      entrer(account, "awa", [salon("rencontre:a", %{"archived" => true})])
      assert salon_par_cle(account, "rencontre:a").archived_at == DateTime.add(premiere, -3, :day)

      entrer(account, "awa", [salon("rencontre:a", %{"archived" => false})])
      room = salon_par_cle(account, "rencontre:a")
      refute Room.archived?(room)
      assert {:ok, _} = ecrire(awa, room)
    end

    test "un hôte qui ne l'envoie jamais ne voit rien changer", %{account: account} do
      awa = entrer(account, "awa", [salon("land:BY")])
      room = salon_par_cle(account, "land:BY")
      refute Room.archived?(room)
      assert {:ok, _} = ecrire(awa, room)
    end
  end

  describe "dans un salon archivé" do
    setup %{account: account} do
      # L'équipe d'abord : elle entre dans un salon le jour de sa création (D015).
      admin = admin_fixture(account)
      awa = entrer(account, "awa", [salon("rencontre:a")])
      paul = entrer(account, "paul", [salon("rencontre:a")])
      room = salon_par_cle(account, "rencontre:a")

      {:ok, key, type} =
        Uploads.store_bytes(png_bytes(), "test/archive-#{System.unique_integer()}")

      piece = %{storage_key: key, filename: "photo.png", content_type: type, byte_size: 10}
      {:ok, message} = ecrire(awa, room, "Merci pour samedi", [piece])
      archivee = archiver(account, awa, "rencontre:a")

      %{awa: awa, paul: paul, admin: admin, room: archivee, message: message}
    end

    test "on relit les messages et on ouvre les pièces jointes", %{
      awa: awa,
      paul: paul,
      room: room,
      message: message
    } do
      assert [%{body: "Merci pour samedi"}] = Messaging.list_messages(room)
      [piece] = message.attachments
      assert Messaging.get_attachment(paul, piece.id)
      assert Messaging.get_visible_message(awa, message.id)
    end

    test "personne n'écrit plus, l'équipe comprise : le serveur refuse", %{
      awa: awa,
      paul: paul,
      admin: admin,
      room: room,
      message: message
    } do
      assert {:error, :archived} = ecrire(paul, room)
      assert {:error, :archived} = ecrire(admin, room)
      assert {:error, :archived} = Messaging.toggle_reaction(paul, message.id, "👍")
      assert {:error, :archived} = Messaging.edit_message(awa, message.id, "Corrigé")
      assert {:error, :archived} = Messaging.delete_message(awa, message.id)
      assert {:error, :archived} = Messaging.toggle_handled(admin, message.id)
      assert {:error, :archived} = Messaging.epingler(admin, message.id)
      assert {:error, :archived} = Messaging.desepingler(admin, room)

      assert Repo.aggregate(from(m in Message, where: m.room_id == ^room.id), :count) == 1
      assert Repo.get!(Message, message.id).body == "Merci pour samedi"
      assert Repo.get!(Message, message.id).active
    end

    test "l'équipe peut encore supprimer un message (modération), un membre non", %{
      awa: awa,
      paul: paul,
      admin: admin,
      message: message
    } do
      assert {:error, _} = Messaging.delete_message(awa, message.id)
      assert {:error, _} = Messaging.delete_message(paul, message.id)
      assert Repo.get!(Message, message.id).active

      assert {:ok, supprime} = Messaging.delete_message(admin, message.id)
      refute supprime.active
      assert supprime.deleted_by_id == admin.id
    end

    test "même une page ouverte avant l'archivage n'y écrit plus", %{paul: paul, room: room} do
      vieille_page = %{room | archived_at: nil}
      assert {:error, :archived} = ecrire(paul, vieille_page)
    end

    test "il ne compte pas dans les non-lus de l'hôte", %{
      account: account,
      paul: paul,
      room: room
    } do
      assert Enum.find(Messaging.archived_rooms(paul), &(&1.id == room.id)).unread
      assert Messaging.unread_rooms(paul) == 0

      entrer(account, "paul", [salon("rencontre:a")])
      assert Messaging.unread_rooms(paul) == 1
    end
  end

  describe "après le délai de lecture" do
    setup %{account: account} do
      admin = admin_fixture(account)
      awa = entrer(account, "awa", [salon("rencontre:a"), salon("rencontre:b")])

      {:ok, key, type} =
        Uploads.store_bytes(png_bytes(), "test/retrait-#{System.unique_integer()}")

      piece = %{storage_key: key, filename: "photo.png", content_type: type, byte_size: 10}

      {:ok, message} = ecrire(awa, salon_par_cle(account, "rencontre:a"), "Souvenir", [piece])
      {:ok, _} = Messaging.toggle_reaction(awa, message.id, "👍")
      {:ok, _} = ecrire(awa, salon_par_cle(account, "rencontre:b"), "Toujours là")

      entrer(account, "awa", [salon("rencontre:a", %{"archived" => true}), salon("rencontre:b")])

      %{
        admin: admin,
        awa: awa,
        room: salon_par_cle(account, "rencontre:a"),
        message: message,
        key: key
      }
    end

    defp retirer(jours) do
      Application.put_env(:kora, :archive_readable_days, 730)
      Messaging.housekeeping(DateTime.add(DateTime.utc_now(), jours, :day))
    end

    test "sans réglage, le salon reste lisible pour toujours (Patrimoware)", %{
      awa: awa,
      room: room
    } do
      Messaging.housekeeping(DateTime.add(DateTime.utc_now(), 3650, :day))
      assert Messaging.get_room(awa, room.id)
      refute Repo.get!(Room, room.id).retired_at
    end

    test "avant le délai, il reste lisible", %{awa: awa, room: room} do
      retirer(729)
      assert Messaging.get_room(awa, room.id)
    end

    test "passé le délai, plus personne n'y a accès, l'équipe comprise", %{
      account: account,
      admin: admin,
      awa: awa,
      room: room,
      message: message
    } do
      [piece] = message.attachments
      retirer(731)

      assert Repo.get!(Room, room.id).retired_at
      refute Repo.exists?(from m in Membership, where: m.room_id == ^room.id and m.active)

      for membre <- [awa, admin] do
        refute Enum.any?(Messaging.list_rooms(membre), &(&1.id == room.id))
        refute Enum.any?(Messaging.archived_rooms(membre), &(&1.id == room.id))
        refute Messaging.get_room(membre, room.id)
        refute Messaging.get_room_by_key(membre, "rencontre:a")
        refute Messaging.get_visible_message(membre, message.id)
        refute Messaging.get_attachment(membre, piece.id)
      end

      assert {:error, :not_found} = Messaging.delete_message(admin, message.id)
      refute Enum.any?(Messaging.idle_rooms(account), &(&1.id == room.id))

      # Le salon qui n'est pas archivé ne bouge pas.
      autre = salon_par_cle(account, "rencontre:b")
      assert Enum.any?(Messaging.list_rooms(awa), &(&1.id == autre.id))
    end

    test "rien n'est effacé : messages, pièces et fichiers restent en base", %{
      room: room,
      message: message,
      key: key
    } do
      retirer(731)

      assert Repo.get(Room, room.id)
      assert Repo.get!(Message, message.id).body == "Souvenir"
      assert Repo.exists?(from a in Attachment, where: a.storage_key == ^key)
      assert File.exists?(Uploads.path(key))
    end

    test "un laissez-passer qui le cite encore ne le rouvre ni ne le recrée", %{
      account: account,
      admin: admin,
      awa: awa,
      room: room
    } do
      retirer(731)

      entrer(account, "awa", [salon("rencontre:a"), salon("rencontre:b")])
      entrer(account, "awa", [salon("rencontre:a", %{"archived" => true})])
      Messaging.sync_managed_rooms(admin, [salon("rencontre:a")])

      assert Repo.aggregate(from(r in Room, where: r.key == "rencontre:a"), :count) == 1
      retire = Repo.get!(Room, room.id)
      assert retire.retired_at
      refute retire.active
      refute Messaging.get_room(awa, room.id)
      refute Messaging.get_room(admin, room.id)
      refute Repo.exists?(from m in Membership, where: m.room_id == ^room.id and m.active)
    end
  end
end
