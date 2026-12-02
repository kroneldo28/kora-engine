defmodule Kora.SsoTest do
  use Kora.DataCase, async: false

  import Kora.Fixtures
  import Swoosh.TestAssertions
  alias Kora.{Accounts, Messaging, Sso}

  @secret "secret-de-test-assez-long-pour-hmac"

  def claims(overrides \\ %{}) do
    now = System.os_time(:second)

    Map.merge(
      %{
        "v" => 1,
        "sub" => "profil-1",
        "email" => "awa@exemple.com",
        "name" => "Awa",
        "rooms" => [%{"key" => "land:BY", "name" => "Bavière", "position" => 20}],
        "iat" => now,
        "exp" => now + 60,
        "jti" => Ecto.UUID.generate()
      },
      overrides
    )
  end

  describe "verify/2" do
    test "accepts a pass once" do
      token = Sso.encode(claims(), @secret)
      assert {:ok, %{"sub" => "profil-1"}} = Sso.verify(token, @secret)
      assert {:error, :replayed} = Sso.verify(token, @secret)
    end

    test "refuses another secret, an altered pass, an expired or too long one" do
      assert {:error, :signature} = Sso.verify(Sso.encode(claims(), "autre"), @secret)

      [payload, sig] = String.split(Sso.encode(claims(), @secret), ".")
      forged = Base.url_encode64(Jason.encode!(claims(%{"sub" => "admin"})), padding: false)
      assert {:error, :signature} = Sso.verify(forged <> "." <> sig, @secret)
      assert {:ok, _} = Sso.verify(payload <> "." <> sig, @secret)

      now = System.os_time(:second)

      assert {:error, :expired} =
               Sso.verify(Sso.encode(claims(%{"exp" => now - 1}), @secret), @secret)

      assert {:error, :too_long} =
               Sso.verify(Sso.encode(claims(%{"exp" => now + 3600}), @secret), @secret)
    end

    test "refuses everything without a configured secret" do
      assert {:error, :not_configured} = Sso.verify(Sso.encode(claims(), ""), nil)
      assert {:error, :not_configured} = Sso.verify(Sso.encode(claims(), ""), "")
    end
  end

  describe "entering from the application" do
    setup do: %{account: account_fixture()}

    test "creates the member, in the open rooms and in their managed rooms", %{account: account} do
      {:ok, user} = Accounts.enter_from_application(account, claims())
      assert user.external_id == "profil-1"

      assert Enum.map(Messaging.list_rooms(user), & &1.name) == [
               "Vos retours",
               "Entre pilotes",
               "Bavière"
             ]
    end

    test "a second member shares the managed room, a third without it does not see it", %{
      account: account
    } do
      {:ok, _} = Accounts.enter_from_application(account, claims())

      {:ok, other} =
        Accounts.enter_from_application(
          account,
          claims(%{"sub" => "profil-2", "email" => "paul@exemple.com"})
        )

      {:ok, third} =
        Accounts.enter_from_application(
          account,
          claims(%{"sub" => "profil-3", "email" => "lea@exemple.com", "rooms" => []})
        )

      assert "Bavière" in Enum.map(Messaging.list_rooms(other), & &1.name)
      refute "Bavière" in Enum.map(Messaging.list_rooms(third), & &1.name)
      assert Repo.aggregate(Kora.Messaging.Room, :count) == 3
    end

    test "a room no longer computed is kept a month, with an e-mail, then left", %{
      account: account
    } do
      {:ok, user} = Accounts.enter_from_application(account, claims())

      {:ok, user} =
        Accounts.enter_from_application(account, claims(%{"rooms" => [], "jti" => "x"}))

      # Still there for a month, and told so.
      assert "Bavière" in Enum.map(Messaging.list_rooms(user), & &1.name)
      assert_email_sent(subject: "Vous quitterez bientôt « Bavière »")

      # A second entry does not send the e-mail again.
      {:ok, _} = Accounts.enter_from_application(account, claims(%{"rooms" => [], "jti" => "y"}))
      refute_email_sent()

      Messaging.housekeeping(DateTime.add(DateTime.utc_now(), 31, :day))
      assert Enum.map(Messaging.list_rooms(user), & &1.name) == ["Vos retours", "Entre pilotes"]
    end

    test "coming back within the month keeps the room", %{account: account} do
      {:ok, _} = Accounts.enter_from_application(account, claims())
      {:ok, _} = Accounts.enter_from_application(account, claims(%{"rooms" => [], "jti" => "x"}))
      {:ok, user} = Accounts.enter_from_application(account, claims(%{"jti" => "y"}))
      Messaging.housekeeping(DateTime.add(DateTime.utc_now(), 31, :day))
      assert "Bavière" in Enum.map(Messaging.list_rooms(user), & &1.name)
    end

    test "an ownerless room goes idle, hidden from members, and wakes up", %{account: account} do
      {:ok, _} = Accounts.enter_from_application(account, claims())
      {:ok, _} = Accounts.enter_from_application(account, claims(%{"rooms" => [], "jti" => "x"}))
      Messaging.housekeeping(DateTime.add(DateTime.utc_now(), 31, :day))
      assert Repo.get_by!(Kora.Messaging.Room, key: "land:BY").idle_since

      {:ok, user} = Accounts.enter_from_application(account, claims(%{"jti" => "y"}))
      refute Repo.get_by!(Kora.Messaging.Room, key: "land:BY").idle_since
      assert "Bavière" in Enum.map(Messaging.list_rooms(user), & &1.name)
    end

    test "a room born of an administrator's own data stays awake (D019)", %{account: account} do
      {:ok, admin} =
        Accounts.enter_from_application(
          account,
          claims(%{"sub" => "profil-admin", "email" => "ronel@exemple.com", "admin" => true})
        )

      Messaging.housekeeping(DateTime.add(DateTime.utc_now(), 31, :day))
      refute Repo.get_by!(Kora.Messaging.Room, key: "land:BY").idle_since

      # The same administrator without that property: the room falls asleep.
      {:ok, _} =
        Accounts.enter_from_application(
          account,
          claims(%{
            "sub" => "profil-admin",
            "email" => "ronel@exemple.com",
            "admin" => true,
            "rooms" => [],
            "jti" => "z"
          })
        )

      Messaging.housekeeping(DateTime.add(DateTime.utc_now(), 31, :day))
      assert Repo.get_by!(Kora.Messaging.Room, key: "land:BY").idle_since

      # Hors de la liste des salons, mais lisible dans « Salons en veille » (D020).
      refute "Bavière" in Enum.map(Messaging.list_rooms(admin), & &1.name)
      assert "Bavière" in Enum.map(Messaging.idle_rooms(account), & &1.name)
    end

    test "writing in a sleeping room wakes it (D022)", %{account: account} do
      {:ok, _} = Accounts.enter_from_application(account, claims())
      {:ok, _} = Accounts.enter_from_application(account, claims(%{"rooms" => [], "jti" => "x"}))
      Messaging.housekeeping(DateTime.add(DateTime.utc_now(), 31, :day))
      salon = Repo.get_by!(Kora.Messaging.Room, key: "land:BY")
      assert salon.idle_since

      {:ok, admin} =
        Accounts.enter_from_application(
          account,
          claims(%{
            "sub" => "profil-admin",
            "email" => "ronel@exemple.com",
            "admin" => true,
            "rooms" => [],
            "jti" => "z"
          })
        )

      {:ok, _} =
        Messaging.create_message(admin, salon, %{
          "body" => "Il reste quelqu'un ?",
          "client_message_id" => Ecto.UUID.generate()
        })

      refute Repo.get!(Kora.Messaging.Room, salon.id).idle_since
      assert "Bavière" in Enum.map(Messaging.list_rooms(admin), & &1.name)
    end

    test "an old invitation account, deactivated, is taken back by its owner (D024)", %{
      account: account
    } do
      # Le compte d'invitation d'avant l'entrée par Patrimoware, désactivé au
      # ménage du 18 septembre : même adresse, jamais rattaché.
      ancien =
        user_fixture(account, %{"name" => "Aminata", "email_address" => "aminata@exemple.com"})

      ancien |> Ecto.Changeset.change(active: false) |> Repo.update!()

      assert {:ok, user} =
               Accounts.enter_from_application(
                 account,
                 claims(%{
                   "sub" => "profil-aminata",
                   "email" => "aminata@exemple.com",
                   "admin" => true
                 })
               )

      assert user.id == ancien.id
      assert user.active
      assert user.external_id == "profil-aminata"
    end

    test "an account deactivated after being linked stays out", %{account: account} do
      {:ok, user} = Accounts.enter_from_application(account, claims())
      user |> Ecto.Changeset.change(active: false) |> Repo.update!()

      assert {:error, :inactive} =
               Accounts.enter_from_application(account, claims(%{"jti" => "encore"}))
    end

    test "the room written in last comes first (D023)", %{account: account} do
      {:ok, awa} = Accounts.enter_from_application(account, claims())
      [premier, second | _] = Messaging.list_rooms(awa)

      {:ok, _} =
        Messaging.create_message(awa, second, %{
          "body" => "Je remonte ce salon",
          "client_message_id" => Ecto.UUID.generate()
        })

      assert [%{id: id_second}, %{id: id_premier} | _] = Messaging.list_rooms(awa)
      assert id_second == second.id
      assert id_premier == premier.id
    end

    test "how many messages are new in each room", %{account: account} do
      {:ok, awa} = Accounts.enter_from_application(account, claims())

      {:ok, lea} =
        Accounts.enter_from_application(
          account,
          claims(%{"sub" => "profil-2", "email" => "lea@exemple.com", "jti" => "b"})
        )

      [salon | _] = Messaging.list_rooms(lea)

      for mot <- ~w(un deux),
          do:
            {:ok, _} =
              Messaging.create_message(lea, salon, %{
                "body" => mot,
                "client_message_id" => Ecto.UUID.generate()
              })

      vu = Enum.find(Messaging.list_rooms(awa), &(&1.id == salon.id))
      assert vu.unread_count == 2
      assert vu.unread

      Messaging.mark_read(awa, salon)
      relu = Enum.find(Messaging.list_rooms(awa), &(&1.id == salon.id))
      assert relu.unread_count == 0
      refute relu.unread
    end

    test "the number of properties travels only when it is shared", %{account: account} do
      {:ok, user} = Accounts.enter_from_application(account, claims(%{"properties" => 3}))
      assert user.properties_count == 3

      {:ok, user} = Accounts.enter_from_application(account, claims(%{"jti" => "c"}))
      refute user.properties_count
    end

    test "administrators are in every room, including the ones created later", %{account: account} do
      {:ok, admin} =
        Accounts.enter_from_application(
          account,
          claims(%{"sub" => "admin", "email" => "a@b.de", "admin" => true, "rooms" => []})
        )

      {:ok, _} = Accounts.enter_from_application(account, claims())
      assert "Bavière" in Enum.map(Messaging.list_rooms(admin), & &1.name)
    end

    test "name and address follow the application", %{account: account} do
      {:ok, _} = Accounts.enter_from_application(account, claims())

      {:ok, user} =
        Accounts.enter_from_application(
          account,
          claims(%{"name" => "Awa K.", "email" => "awa.k@exemple.com"})
        )

      assert {user.name, user.email_address} == {"Awa K.", "awa.k@exemple.com"}
    end

    test "an invited member keeps their account on first entry", %{account: account} do
      invited = user_fixture(account, %{"email_address" => "awa@exemple.com"})
      {:ok, user} = Accounts.enter_from_application(account, claims())
      assert user.id == invited.id
    end

    test "never takes over an address already tied to another profile", %{account: account} do
      {:ok, first} = Accounts.enter_from_application(account, claims())

      assert {:error, _} =
               Accounts.enter_from_application(account, claims(%{"sub" => "profil-9"}))

      assert Repo.get!(Kora.Accounts.User, first.id).external_id == "profil-1"
    end

    test "each member reads the rooms in their language", %{account: account} do
      rooms = [
        %{
          "key" => "land:BY",
          "name" => "Biens en Bavière",
          "names" => %{"de" => "Immobilien in Bayern"}
        }
      ]

      {:ok, fr} = Accounts.enter_from_application(account, claims(%{"rooms" => rooms}))

      {:ok, de} =
        Accounts.enter_from_application(
          account,
          claims(%{
            "sub" => "profil-2",
            "email" => "paul@exemple.com",
            "locale" => "de",
            "rooms" => rooms
          })
        )

      assert "Biens en Bavière" in Enum.map(Messaging.list_rooms(fr), & &1.name)
      assert "Immobilien in Bayern" in Enum.map(Messaging.list_rooms(de), & &1.name)
      # An untranslated room falls back to the community's language.
      assert "Vos retours" in Enum.map(Messaging.list_rooms(de), & &1.name)
      assert Repo.aggregate(Kora.Messaging.Room, :count) == 3
    end

    test "an unknown language falls back to French", %{account: account} do
      {:ok, user} = Accounts.enter_from_application(account, claims(%{"locale" => "xx"}))
      assert user.locale == "fr"
    end

    test "the host decides who administers the club", %{account: account} do
      {:ok, user} = Accounts.enter_from_application(account, claims(%{"admin" => true}))
      assert user.role == "administrator"
      {:ok, user} = Accounts.enter_from_application(account, claims())
      assert user.role == "member"
    end

    test "a deactivated member stays out", %{account: account} do
      {:ok, user} = Accounts.enter_from_application(account, claims())
      user |> Ecto.Changeset.change(active: false) |> Repo.update!()
      assert {:error, :inactive} = Accounts.enter_from_application(account, claims())
    end
  end
end
