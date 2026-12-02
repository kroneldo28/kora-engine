defmodule KoraWeb.SynchroTest do
  @moduledoc """
  D040 : la synchronisation d'un membre par l'hôte (`POST /api/synchro`,
  audience `sync`). Les claims d'un laissez-passer, appliqués comme à l'entrée,
  sans session : le membre est dans ses salons, vu et compté avant d'être venu.
  """
  use KoraWeb.ConnCase, async: false

  import Kora.Fixtures
  alias Kora.{Accounts, Messaging, Repo, Sso}
  alias Kora.Accounts.{Session, User}
  alias Kora.Messaging.Room

  @secret "secret-de-test-assez-long-pour-hmac"

  setup %{conn: conn} do
    Application.put_env(:kora, :sso_secret, @secret)
    Application.put_env(:kora, :leaving_grace_days, 0)

    on_exit(fn ->
      Application.put_env(:kora, :sso_secret, nil)
      Application.delete_env(:kora, :leaving_grace_days)
    end)

    %{account: account_fixture(), conn: %{conn | host: "club.lvh.me"}}
  end

  defp rencontre(cle),
    do: %{"key" => cle, "name" => "Rencontre #{cle}", "members_visible" => true}

  defp claims(extra) do
    sso_claims(
      Map.merge(
        %{
          "aud" => "sync",
          "sub" => "adulte-1",
          "email" => "awa@exemple.com",
          "name" => "Awa · Famille Diallo",
          "rooms" => [rencontre("rencontre:lyon")]
        },
        extra
      )
    )
  end

  defp synchro(extra \\ %{}), do: extra |> claims() |> Sso.encode(@secret)

  defp poster(token, chemin \\ "/api/synchro"),
    do: build_conn() |> Map.put(:host, "club.lvh.me") |> post(chemin, %{"token" => token})

  defp membre(account, sub \\ "adulte-1"),
    do: Repo.get_by(User, account_id: account.id, external_id: sub)

  defp salon(account, cle), do: Repo.get_by!(Room, account_id: account.id, key: cle)

  test "crée le membre et le met dans ses salons, sans session", %{conn: conn, account: account} do
    conn = post(conn, ~p"/api/synchro", %{"token" => synchro()})
    assert json_response(conn, 200) == %{"ok" => true}
    refute Map.has_key?(conn.resp_cookies, "_kora_key")

    user = membre(account)
    assert user.name == "Awa · Famille Diallo"
    assert user.email_address == "awa@exemple.com"
    assert is_nil(user.last_authenticated_at)
    assert Repo.aggregate(Session, :count) == 0

    assert Messaging.get_room_by_key(user, "rencontre:lyon")
    # Les salons ouverts aussi, comme à l'entrée.
    assert length(Messaging.list_rooms(user)) == 3
  end

  test "met à jour le membre et ses salons, et reste idempotente", %{account: account} do
    assert json_response(poster(synchro()), 200)
    user = membre(account)

    assert json_response(
             poster(
               synchro(%{
                 "name" => "Awa · Famille Diallo-Ndi",
                 "country" => "FR",
                 "badge" => %{"kind" => "organizer", "label" => "Organise des rencontres"},
                 "rooms" => [rencontre("rencontre:paris")]
               })
             ),
             200
           )

    mis_a_jour = membre(account)
    assert mis_a_jour.id == user.id
    assert mis_a_jour.name == "Awa · Famille Diallo-Ndi"
    assert mis_a_jour.country == "FR"
    assert mis_a_jour.host_badge_kind == "organizer"
    assert Messaging.get_room_by_key(mis_a_jour, "rencontre:paris")
    refute Messaging.get_room_by_key(mis_a_jour, "rencontre:lyon")

    avant = Repo.aggregate(Kora.Messaging.Membership, :count)
    assert json_response(poster(synchro(%{"rooms" => [rencontre("rencontre:paris")]})), 200)
    assert json_response(poster(synchro(%{"rooms" => [rencontre("rencontre:paris")]})), 200)
    assert Repo.aggregate(Kora.Messaging.Membership, :count) == avant
    assert Repo.aggregate(User, :count) == 1
  end

  test "l'entrée qui suit garde le même membre et note sa venue", %{account: account} do
    assert json_response(poster(synchro()), 200)
    user = membre(account)

    {:ok, entre} = Accounts.enter_from_application(account, Map.delete(claims(%{}), "aud"))
    assert entre.id == user.id
    assert entre.last_authenticated_at
  end

  describe "le jeton" do
    test "refusé avec une autre audience, sans audience, expiré ou rejoué", %{account: account} do
      for token <- [
            synchro(%{"aud" => "unread"}),
            claims(%{}) |> Map.delete("aud") |> Sso.encode(@secret),
            synchro(%{"exp" => System.os_time(:second) - 1}),
            synchro(%{"exp" => System.os_time(:second) + 3600}),
            synchro() |> String.replace(~r/\.[^.]+$/, ".AAAA"),
            synchro(%{"email" => nil}),
            synchro(%{"rooms" => "rencontre:lyon"})
          ] do
        assert json_response(poster(token), 403) == %{"error" => "refused"}
      end

      refute membre(account)

      token = synchro()
      assert json_response(poster(token), 200)
      assert json_response(poster(token), 403)
    end

    test "un jeton de synchronisation n'ouvre pas de session à /sso", %{conn: conn} do
      conn = post(conn, ~p"/sso", %{"token" => synchro()})
      assert html_response(conn, 403)
      assert Repo.aggregate(Session, :count) == 0
    end

    test "une requête des non-lus ne synchronise personne", %{account: account} do
      token =
        %{
          "v" => 1,
          "aud" => "unread",
          "sub" => "adulte-1",
          "exp" => System.os_time(:second) + 60,
          "jti" => Ecto.UUID.generate()
        }
        |> Sso.encode(@secret)

      assert json_response(poster(token), 403)
      refute membre(account)
    end
  end

  describe "avant sa première visite" do
    setup %{account: account} do
      assert json_response(poster(synchro()), 200)

      {:ok, autre} =
        Accounts.enter_from_application(
          account,
          sso_claims(%{
            "sub" => "adulte-2",
            "email" => "kofi@exemple.com",
            "name" => "Kofi · Famille Mensah",
            "rooms" => [rencontre("rencontre:lyon")]
          })
        )

      %{synchronise: membre(account), autre: autre, room: salon(account, "rencontre:lyon")}
    end

    test "il apparaît dans un salon aux membres visibles", %{
      synchronise: synchronise,
      autre: autre,
      room: room
    } do
      assert synchronise.id in Enum.map(Messaging.room_participants(room, autre), & &1.id)
      assert synchronise.id in Enum.map(Messaging.nommables(room), & &1.id)
    end

    test "ses non-lus se comptent, et il n'est pas encore « venu »", %{
      autre: autre,
      room: room
    } do
      {:ok, _} =
        Messaging.create_message(autre, room, %{
          "body" => "Bienvenue à toutes les familles",
          "client_message_id" => Ecto.UUID.generate()
        })

      token =
        %{
          "v" => 1,
          "aud" => "unread",
          "sub" => "adulte-1",
          "exp" => System.os_time(:second) + 60,
          "jti" => Ecto.UUID.generate()
        }
        |> Sso.encode(@secret)

      assert json_response(poster(token, "/api/non-lus"), 200) == %{
               "rooms" => 1,
               "member" => false
             }
    end

    test "la bienvenue de l'hôte, envoyée à la synchronisation, se compte (D044)", %{
      account: account
    } do
      {:ok, _ronel} =
        Accounts.enter_from_application(
          account,
          sso_claims(%{
            "sub" => "ronel",
            "email" => "ronel@exemple.com",
            "name" => "Ronel",
            "admin" => true
          })
        )

      bienvenue = %{"welcome" => %{"from" => "ronel", "text" => "Bienvenue sur Baraza"}}

      assert json_response(
               poster(
                 synchro(Map.merge(bienvenue, %{"sub" => "adulte-3", "email" => "c@exemple.com"}))
               ),
               200
             )

      token =
        %{
          "v" => 1,
          "aud" => "unread",
          "sub" => "adulte-3",
          "exp" => System.os_time(:second) + 60,
          "jti" => Ecto.UUID.generate()
        }
        |> Sso.encode(@secret)

      assert %{"rooms" => rooms, "member" => false} =
               json_response(poster(token, "/api/non-lus"), 200)

      assert rooms >= 1
    end

    test "il ne reçoit pas de récapitulatif par e-mail", %{
      account: account,
      synchronise: synchronise,
      autre: autre
    } do
      ids = account.id |> Messaging.digest_recipients() |> Enum.map(& &1.id)
      refute synchronise.id in ids
      assert autre.id in ids
    end
  end
end
