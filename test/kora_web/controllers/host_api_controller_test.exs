defmodule KoraWeb.HostApiControllerTest do
  use KoraWeb.ConnCase, async: false

  import Kora.Fixtures
  alias Kora.{Accounts, Messaging, Sso}

  @secret "secret-de-test-assez-long-pour-hmac"

  setup %{conn: conn} do
    Application.put_env(:kora, :sso_secret, @secret)
    on_exit(fn -> Application.put_env(:kora, :sso_secret, nil) end)
    account = account_fixture()

    {:ok, member} =
      Accounts.enter_from_application(
        account,
        sso_claims(%{"sub" => "p-1", "rooms" => []})
      )

    %{account: account, member: member, conn: %{conn | host: "club.lvh.me"}}
  end

  defp api_token(claims \\ %{}) do
    Map.merge(
      %{
        "v" => 1,
        "aud" => "unread",
        "sub" => "p-1",
        "exp" => System.os_time(:second) + 60,
        "jti" => Ecto.UUID.generate()
      },
      claims
    )
    |> Sso.encode(@secret)
  end

  test "tells the host how many rooms have something new, and nothing else", %{
    conn: conn,
    account: account,
    member: member
  } do
    assert json_response(post(conn, ~p"/api/non-lus", %{"token" => api_token()}), 200) == %{
             "rooms" => 0,
             "member" => true
           }

    other = user_fixture(account)
    [room | _] = Messaging.list_rooms(member)

    {:ok, _} =
      Messaging.create_message(other, room, %{
        "body" => "Du nouveau",
        "client_message_id" => Ecto.UUID.generate()
      })

    assert json_response(
             post(build_conn() |> Map.put(:host, "club.lvh.me"), ~p"/api/non-lus", %{
               "token" => api_token()
             }),
             200
           ) ==
             %{"rooms" => 1, "member" => true}
  end

  test "says the member is unknown while they have never come to the club", %{conn: conn} do
    jamais_venu =
      Map.new(%{
        "v" => 1,
        "aud" => "unread",
        "sub" => "p-inconnu",
        "exp" => System.os_time(:second) + 60,
        "jti" => Ecto.UUID.generate()
      })
      |> Sso.encode(@secret)

    assert json_response(post(conn, ~p"/api/non-lus", %{"token" => jamais_venu}), 200) == %{
             "rooms" => 0,
             "member" => false
           }
  end

  test "refuses a forged request, and a sign-in pass used as a request", %{conn: conn} do
    forged =
      Map.new(%{
        "v" => 1,
        "aud" => "unread",
        "sub" => "p-1",
        "exp" => System.os_time(:second) + 60,
        "jti" => "x"
      })
      |> Sso.encode("autre")

    assert json_response(post(conn, ~p"/api/non-lus", %{"token" => forged}), 403)

    pass = sso_claims(%{"sub" => "p-1"}) |> Sso.encode(@secret)

    assert json_response(
             post(build_conn() |> Map.put(:host, "club.lvh.me"), ~p"/api/non-lus", %{
               "token" => pass
             }),
             403
           )
  end

  test "an API request cannot open a session", %{conn: conn} do
    conn = post(conn, ~p"/sso", %{"token" => api_token()})
    assert html_response(conn, 403)
  end

  describe "departure (D025)" do
    test "a deleted account leaves no name, address, photo or session in the club", %{
      conn: conn,
      account: account,
      member: member
    } do
      [room | _] = Messaging.list_rooms(member)

      {:ok, message} =
        Messaging.create_message(member, room, %{
          "body" => "Bonjour à tous",
          "client_message_id" => Ecto.UUID.generate()
        })

      Accounts.create_session(member)
      member |> Ecto.Changeset.change(bio: "Investisseur à Leipzig") |> Kora.Repo.update!()

      assert json_response(
               post(conn, ~p"/api/depart", %{"token" => api_token(%{"aud" => "leave"})}),
               200
             ) == %{"erased" => true}

      parti = Kora.Repo.reload!(member)
      assert parti.name == "Ancien membre"
      refute parti.active
      refute parti.external_id
      refute parti.bio
      refute parti.email_address =~ "exemple"
      assert Kora.Repo.aggregate(Kora.Accounts.Session, :count) == 0

      # Le message reste dans la conversation des autres, sans nom.
      assert [%{body: "Bonjour à tous", creator: %{name: "Ancien membre"}}] =
               room |> Messaging.list_messages() |> Enum.filter(&(&1.id == message.id))

      # Le même compte revenu plus tard repart de zéro.
      {:ok, revenu} =
        Accounts.enter_from_application(
          account,
          sso_claims(%{"sub" => "p-1", "rooms" => [], "jti" => "retour"})
        )

      refute revenu.id == member.id
    end

    test "someone who never came to the club: nothing to erase", %{conn: conn} do
      assert json_response(
               post(conn, ~p"/api/depart", %{
                 "token" => api_token(%{"aud" => "leave", "sub" => "jamais-venu"})
               }),
               200
             ) == %{"erased" => false}
    end

    test "an unread request cannot erase anyone", %{conn: conn, member: member} do
      assert json_response(post(conn, ~p"/api/depart", %{"token" => api_token()}), 403)
      assert Kora.Repo.reload!(member).active
    end
  end
end
