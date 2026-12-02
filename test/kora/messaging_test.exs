defmodule Kora.MessagingTest do
  use Kora.DataCase, async: false

  import Kora.Fixtures
  import Swoosh.TestAssertions
  alias Kora.Messaging
  alias Kora.Messaging.Membership
  alias Kora.Workers.DailyDigest

  setup do
    account = account_fixture()
    author = user_fixture(account, %{"name" => "Awa"})
    reader = user_fixture(account, %{"name" => "Paul"})
    %{account: account, author: author, reader: reader, room: room_of(author)}
  end

  defp post(user, room, body \\ "Bonjour") do
    Messaging.create_message(user, room, %{
      "body" => body,
      "client_message_id" => Ecto.UUID.generate()
    })
  end

  test "a message reaches the community's open pages", %{
    account: account,
    author: author,
    room: room
  } do
    Messaging.subscribe(account)
    {:ok, message} = post(author, room)
    assert_receive {:message_created, ^message}
  end

  test "unread for the others, not for the author", %{author: author, reader: reader, room: room} do
    {:ok, _} = post(author, room)
    assert hd(Messaging.list_rooms(reader)).unread
    refute hd(Messaging.list_rooms(author)).unread

    Messaging.mark_read(reader, room)
    refute hd(Messaging.list_rooms(reader)).unread
  end

  test "an empty message is refused, an image alone is not", %{author: author, room: room} do
    assert {:error, changeset} = post(author, room, "   ")
    assert %{body: ["Écrivez un message ou joignez une image."]} = errors_on(changeset)

    image = %{
      storage_key: "2026/09/x.png",
      filename: "x.png",
      content_type: "image/png",
      byte_size: 10
    }

    assert {:ok, message} =
             Messaging.create_message(
               author,
               room,
               %{"body" => "", "client_message_id" => Ecto.UUID.generate()},
               [image]
             )

    assert [%{filename: "x.png"}] = message.attachments
  end

  test "a double send is recognised", %{author: author, room: room} do
    attrs = %{"body" => "Une fois", "client_message_id" => Ecto.UUID.generate()}
    {:ok, _} = Messaging.create_message(author, room, attrs)
    assert {:error, changeset} = Messaging.create_message(author, room, attrs)
    assert Messaging.duplicate?(changeset)
  end

  test "the author takes back their message within the day, an administrator always", %{
    account: account,
    author: author,
    reader: reader,
    room: room
  } do
    {:ok, message} = post(author, room)
    assert {:error, :forbidden} = Messaging.delete_message(reader, message.id)

    # Passé vingt-quatre heures, le message appartient à la conversation (D020).
    demain = DateTime.add(DateTime.utc_now(), 25, :hour)
    refute Messaging.can_delete?(author, message, demain)
    assert Messaging.can_delete?(author, message, DateTime.add(DateTime.utc_now(), 23, :hour))
    assert Messaging.can_delete?(admin_fixture(account), message, demain)

    # L'auteur se reprend : il ne reste rien.
    assert {:ok, _} = Messaging.delete_message(author, message.id)
    assert Messaging.list_messages(room) == []
  end

  test "an administrator's deletion leaves a line in place of the message", %{
    account: account,
    author: author,
    room: room
  } do
    {:ok, message} = post(author, room)
    admin = admin_fixture(account)
    assert {:ok, _} = Messaging.delete_message(admin, message.id)

    assert [trace] = Messaging.list_messages(room)
    refute trace.active
    assert trace.deleted_by.id == admin.id
    assert trace.deleted_at

    # Et on ne supprime pas deux fois.
    assert {:error, :not_found} = Messaging.delete_message(admin, message.id)
  end

  test "nobody reaches another community's messages", %{author: author, room: room} do
    {:ok, message} = post(author, room)
    stranger = user_fixture(account_fixture("autre"))
    assert {:error, :not_found} = Messaging.delete_message(stranger, message.id)
    refute Messaging.get_room(stranger, room.id)
  end

  test "pages go back in time", %{author: author, room: room} do
    for i <- 1..(Messaging.page_size() + 3), do: {:ok, _} = post(author, room, "m#{i}")
    page = Messaging.list_messages(room)
    assert length(page) == Messaging.page_size()
    assert List.last(page).body == "m#{Messaging.page_size() + 3}"
    older = Messaging.list_messages(room, before: hd(page).id)
    assert Enum.map(older, & &1.body) == ["m1", "m2", "m3"]
  end

  describe "salon d'équipe (D028)" do
    test "un salon « team » n'accueille que l'équipe ; il s'ouvre à tous au lancement", %{
      account: account
    } do
      {:ok, feedbacks} = Messaging.create_room(account, %{name: "Feedbacks", position: 3})
      feedbacks |> Ecto.Changeset.change(type: "team") |> Kora.Repo.update!()

      pilote = user_fixture(account, %{"name" => "Pia"})
      refute Enum.any?(Messaging.list_rooms(pilote), &(&1.id == feedbacks.id))

      admin = admin_fixture(account)
      Messaging.sync_managed_rooms(admin, [])
      assert Enum.any?(Messaging.list_rooms(admin), &(&1.id == feedbacks.id))
    end
  end

  describe "mentions (D027)" do
    test "« @Nom » nomme un membre du salon, pas l'auteur ni un inconnu", %{
      account: account,
      author: author,
      reader: reader,
      room: room
    } do
      ana = user_fixture(account, %{"name" => "Ana"})
      ana_maria = user_fixture(account, %{"name" => "Ana Maria"})
      # On ne nomme que ceux qu'on voit : ceux qui ont écrit dans le salon (D015).
      for membre <- [reader, ana, ana_maria], do: {:ok, _} = post(membre, room, "Présent")

      noms = fn body ->
        body |> Messaging.mentionnes(room, author.id) |> Enum.map(& &1.name) |> Enum.sort()
      end

      assert noms.("Merci @Paul, et @Awa aussi") == ["Paul"]
      assert noms.("@Ana Maria, tu as vu ?") == ["Ana Maria"]
      assert noms.("@Ana et @Ana Maria") == ["Ana", "Ana Maria"]
      assert noms.("@Anabelle n'est pas là") == []
      assert noms.("ecrire à contact@Paul.de") == []
      assert noms.("Pas de mention ici") == []
    end

    test "un membre qui n'a jamais écrit dans le salon ne se nomme pas (D015)", %{
      author: author,
      room: room
    } do
      {:ok, message} = post(author, room, "Bonjour @Paul")
      assert message.mentions == []
      refute Enum.any?(Messaging.nommables(room), &(&1.name == "Paul"))
    end

    test "le membre nommé voit un « @ » sur le salon ; le lire l'éteint", %{
      author: author,
      reader: reader,
      room: room
    } do
      {:ok, _} = post(reader, room, "Présent")
      Messaging.mark_read(reader, room)
      {:ok, message} = post(author, room, "Une question pour @Paul")
      assert [%{user_id: id}] = message.mentions
      assert id == reader.id

      salon = Enum.find(Messaging.list_rooms(reader), &(&1.id == room.id))
      assert salon.mention_count == 1
      assert Enum.find(Messaging.list_rooms(author), &(&1.id == room.id)).mention_count == 0

      Messaging.mark_read(reader, room)
      assert Enum.find(Messaging.list_rooms(reader), &(&1.id == room.id)).mention_count == 0
    end

    test "corriger un message recalcule ses mentions", %{
      author: author,
      reader: reader,
      room: room
    } do
      {:ok, _} = post(reader, room, "Présent")
      Messaging.mark_read(reader, room)
      {:ok, message} = post(author, room, "Pour @Paul")
      {:ok, corrige} = Messaging.edit_message(author, message.id, "Pour personne")
      assert corrige.mentions == []
      assert Enum.find(Messaging.list_rooms(reader), &(&1.id == room.id)).mention_count == 0
    end

    test "l'e-mail du soir dit qu'on vous a nommé", %{author: author, reader: reader, room: room} do
      {:ok, _} = post(reader, room, "Présent")
      Messaging.mark_read(reader, room)
      {:ok, _} = post(author, room, "Bonjour @Paul")
      DailyDigest.perform(%Oban.Job{})

      assert_email_sent(fn email ->
        assert email.to == [{reader.name, reader.email_address}]
        assert email.subject =~ "dont 1 pour vous"
        assert email.text_body =~ "dont 1 message qui vous nomme"
      end)
    end
  end

  describe "e-mail notifications (D014)" do
    # Oban runs inline in tests: the job runs as the message is posted.
    test "a plain message sends no e-mail", %{author: author, room: room} do
      {:ok, _} = post(author, room, "Bonjour à tous")
      refute_email_sent()
    end

    test "a reply sends no e-mail of its own: it waits for the digest (D020)", %{
      author: author,
      reader: reader,
      room: room
    } do
      {:ok, question} = post(reader, room, "Une question")

      {:ok, _} =
        Messaging.create_message(author, room, %{
          "body" => "Première réponse",
          "client_message_id" => Ecto.UUID.generate(),
          "reply_to_id" => to_string(question.id)
        })

      refute_email_sent()

      DailyDigest.perform(%Oban.Job{})

      assert_email_sent(fn email ->
        assert email.to == [{reader.name, reader.email_address}]
        assert email.subject =~ "dont 1 pour vous"
        assert email.text_body =~ "dont 1 réponse à vos messages"
      end)
    end

    test "the daily digest lists what is new, once, and nothing when nothing is", %{
      author: author,
      reader: reader,
      room: room
    } do
      {:ok, _} = post(author, room, "Un")
      {:ok, _} = post(author, room, "Deux")

      DailyDigest.perform(%Oban.Job{})

      assert_email_sent(fn email ->
        assert email.to == [{reader.name, reader.email_address}]
        assert email.subject == "Du nouveau au club : 2 nouveaux messages"
        assert email.text_body =~ "Vos retours : 2 nouveaux messages"
        # Un bouton par salon, qui mène droit au salon (D020).
        assert email.html_body =~ "Ouvrir Vos retours"
      end)

      # One e-mail only: the author's own messages are not news to them.
      refute_email_sent()

      DailyDigest.perform(%Oban.Job{})
      refute_email_sent()
    end

    test "a room read since the last digest drops out of it", %{
      author: author,
      reader: reader,
      room: room
    } do
      {:ok, _} = post(author, room, "Un")
      Messaging.mark_read(reader, room)
      DailyDigest.perform(%Oban.Job{})
      refute_email_sent()
    end
  end

  test "the evening run sends its heartbeat, even with nothing to tell" do
    test = self()
    Application.put_env(:kora, :pulsation_req, plug: {Req.Test, Kora.Pulsation})
    Application.put_env(:kora, :heartbeats, %{digest: "https://heartbeat.example/m1-soir"})

    on_exit(fn ->
      Application.delete_env(:kora, :pulsation_req)
      Application.delete_env(:kora, :heartbeats)
    end)

    Req.Test.stub(Kora.Pulsation, fn conn ->
      send(test, :pulsation)
      Plug.Conn.send_resp(conn, 200, "OK")
    end)

    DailyDigest.perform(%Oban.Job{})
    assert_received :pulsation
  end

  test "one reaction per member: another emoji replaces it", %{
    author: author,
    reader: reader,
    room: room
  } do
    {:ok, m} = post(author, room)
    {:ok, _} = Messaging.toggle_reaction(reader, m.id, "👍")
    {:ok, m} = Messaging.toggle_reaction(reader, m.id, "❤️")
    assert [%{emoji: "❤️"}] = m.reactions
  end

  test "only administrators post in an « Annonces » room", %{account: account, author: author} do
    {:ok, annonces} = Messaging.create_room(account, %{name: "Annonces", position: 0})
    annonces = annonces |> Ecto.Changeset.change(admins_only: true) |> Repo.update!()

    assert {:error, :admins_only} = post(author, annonces, "Pub !")
    admin = admin_fixture(account)
    assert {:ok, _} = post(admin, annonces, "Bienvenue au club")
  end
end
