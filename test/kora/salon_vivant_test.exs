defmodule Kora.SalonVivantTest do
  use Kora.DataCase, async: false

  import Kora.Fixtures
  alias Kora.Messaging
  alias KoraWeb.RoomLive.{Bulle, Fil}

  setup do
    account = account_fixture()
    awa = user_fixture(account, %{"name" => "Awa Diallo"})
    paul = user_fixture(account, %{"name" => "Paul"})
    %{account: account, awa: awa, paul: paul, room: room_of(awa)}
  end

  defp post(user, room, body, extra \\ %{}) do
    {:ok, m} =
      Messaging.create_message(
        user,
        room,
        Map.merge(%{"body" => body, "client_message_id" => Ecto.UUID.generate()}, extra)
      )

    m
  end

  describe "reactions" do
    test "an emoji goes on, the same one comes off", %{awa: awa, paul: paul, room: room} do
      m = post(awa, room, "Bonjour")
      {:ok, m} = Messaging.toggle_reaction(paul, m.id, "👍")
      {:ok, m} = Messaging.toggle_reaction(awa, m.id, "👍")
      assert [{"👍", 2, true, _}] = Bulle.reactions(m, awa)
      {:ok, m} = Messaging.toggle_reaction(awa, m.id, "👍")
      assert [{"👍", 1, false, "Paul"}] = Bulle.reactions(m, awa)
    end

    test "only the offered emojis, only in one's rooms", %{awa: awa, room: room} do
      m = post(awa, room, "Bonjour")
      assert {:error, :emoji} = Messaging.toggle_reaction(awa, m.id, "<script>")
      stranger = account_fixture("autre") |> user_fixture()
      assert {:error, :not_found} = Messaging.toggle_reaction(stranger, m.id, "👍")
    end
  end

  describe "edits and handled marks" do
    test "the author corrects, nobody else", %{awa: awa, paul: paul, room: room} do
      m = post(awa, room, "Bonjuor")
      assert {:error, :forbidden} = Messaging.edit_message(paul, m.id, "Piraté")
      {:ok, m} = Messaging.edit_message(awa, m.id, "Bonjour")
      assert m.body == "Bonjour" and m.edited_at
      assert {:error, %Ecto.Changeset{}} = Messaging.edit_message(awa, m.id, "  ")
    end

    test "only an administrator marks a message handled", %{
      account: account,
      awa: awa,
      paul: paul,
      room: room
    } do
      m = post(awa, room, "Le tableau de bord ne charge pas")
      assert {:error, :forbidden} = Messaging.toggle_handled(paul, m.id)
      admin = admin_fixture(account)
      {:ok, m} = Messaging.toggle_handled(admin, m.id)
      assert m.handled_at && m.handled_by.id == admin.id
      {:ok, m} = Messaging.toggle_handled(admin, m.id)
      refute m.handled_at
    end
  end

  describe "replies" do
    test "a reply quotes a message of the same room, never of another", %{
      awa: awa,
      paul: paul,
      room: room
    } do
      original = post(awa, room, "Une question sur l'AfA")
      reply = post(paul, room, "Voici", %{"reply_to_id" => to_string(original.id)})
      assert reply.reply_to.id == original.id
      assert Bulle.extrait(reply.reply_to) == "Une question sur l'AfA"

      [_, other_room] = Messaging.list_rooms(paul)
      elsewhere = post(paul, other_room, "Ailleurs", %{"reply_to_id" => to_string(original.id)})
      refute elsewhere.reply_to_id
    end
  end

  describe "how the thread reads" do
    test "groups an author's close messages, marks days and the first unread", %{
      awa: awa,
      paul: paul
    } do
      at = fn iso -> DateTime.from_iso8601(iso) |> elem(1) end

      messages = [
        %Kora.Messaging.Message{
          id: 1,
          creator_id: awa.id,
          inserted_at: at.("2026-09-17T08:00:00Z")
        },
        %Kora.Messaging.Message{
          id: 2,
          creator_id: awa.id,
          inserted_at: at.("2026-09-17T08:02:00Z")
        },
        %Kora.Messaging.Message{
          id: 3,
          creator_id: awa.id,
          inserted_at: at.("2026-09-17T08:20:00Z")
        },
        %Kora.Messaging.Message{
          id: 4,
          creator_id: paul.id,
          inserted_at: at.("2026-09-18T07:00:00Z")
        },
        %Kora.Messaging.Message{
          id: 5,
          creator_id: paul.id,
          inserted_at: at.("2026-09-18T07:01:00Z")
        }
      ]

      [m1, m2, m3, m4, m5] =
        Fil.decorate(messages,
          reader_id: awa.id,
          last_read_at: at.("2026-09-17T09:00:00Z"),
          today: ~D[2026-09-18]
        )

      assert {m1.day_label, m1.grouped} == {"Hier", false}
      assert m2.grouped
      # Two messages in a row are grouped, however far apart in the day (D018).
      assert m3.grouped
      assert {m4.day_label, m4.first_unread, m4.grouped} == {"Aujourd'hui", true, false}
      assert m5.grouped and not m5.first_unread
    end

    test "older days read as a date", _ do
      assert Fil.day_label(~D[2026-09-14], ~D[2026-09-18]) == "lundi 14 septembre"
      assert Fil.day_label(~D[2025-12-31], ~D[2026-09-18]) == "mercredi 31 décembre 2025"
    end

    test "a country becomes its flag, anything else nothing", _ do
      assert Bulle.flag("FR") == "🇫🇷"
      assert Bulle.flag("fr") == nil
      assert Bulle.flag(nil) == nil
      assert Bulle.initiales("Awa Diallo Ba") == "AD"
    end
  end
end
