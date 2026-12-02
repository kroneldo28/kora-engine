defmodule KoraWeb.SessionControllerTest do
  use KoraWeb.ConnCase, async: false

  import Kora.Fixtures
  import Swoosh.TestAssertions

  setup %{conn: conn} do
    account = account_fixture()
    %{account: account, user: user_fixture(account), conn: %{conn | host: "club.lvh.me"}}
  end

  defp link_and_code do
    assert_email_sent(fn email ->
      [_, token] = Regex.run(~r{/entrer/lien/([\w-]+)}, email.text_body)
      [_, code] = Regex.run(~r/ce code : (\d{3} \d{3})/, email.text_body)
      send(self(), {:sign_in, token, code})
    end)

    assert_received {:sign_in, token, code}
    {token, code}
  end

  test "an unknown community answers 404", %{conn: conn} do
    conn = get(%{conn | host: "inconnu.lvh.me"}, ~p"/entrer")
    assert html_response(conn, 404)
  end

  test "an unknown address gets the same answer, and no e-mail", %{conn: conn} do
    conn = post(conn, ~p"/entrer", %{"email" => "personne@exemple.com"})
    assert redirected_to(conn) == ~p"/entrer/code"

    assert Phoenix.Flash.get(conn.assigns.flash, :info) =~
             "Si cette adresse est celle d'un membre"

    refute_email_sent()
  end

  test "the link opens a session after one click", %{conn: conn, user: user} do
    post(conn, ~p"/entrer", %{"email" => user.email_address})
    {token, _code} = link_and_code()

    # The GET only shows a button: a mail scanner opening it spends nothing.
    assert html_response(get(conn, ~p"/entrer/lien/#{token}"), 200) =~ "Entrer dans Club club"

    conn = post(conn, ~p"/entrer/lien/#{token}")
    assert redirected_to(conn) == ~p"/"
    assert html_response(get(recycle(conn), ~p"/salons"), 200) =~ "Vos retours"
  end

  test "the code opens a session on another device", %{conn: conn, user: user} do
    conn = post(conn, ~p"/entrer", %{"email" => user.email_address})
    {_token, code} = link_and_code()

    conn = post(recycle(conn), ~p"/entrer/code", %{"code" => code})
    assert redirected_to(conn) == ~p"/"
  end

  test "a wrong code says so", %{conn: conn, user: user} do
    conn = post(conn, ~p"/entrer", %{"email" => user.email_address})
    {_token, code} = link_and_code()
    wrong = if code == "000 000", do: "111111", else: "000000"

    conn = post(recycle(conn), ~p"/entrer/code", %{"code" => wrong})
    assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Ce code ne correspond pas"
  end

  test "the rooms require a session", %{conn: conn} do
    assert redirected_to(get(conn, ~p"/salons/1")) == ~p"/entrer"
  end

  test "signing out closes the session", %{conn: conn, user: user} do
    conn = sign_in(conn, user)
    conn = delete(conn, ~p"/sortir")
    assert redirected_to(conn) == ~p"/entrer"
    assert redirected_to(get(recycle(conn), ~p"/salons")) == ~p"/entrer"
  end

  describe "the invitation" do
    test "a wrong code shows the way back", %{conn: conn} do
      assert html_response(get(conn, ~p"/rejoindre/mauvais-code"), 404) =~ "ne fonctionne plus"
    end

    test "joins and sends the e-mail", %{conn: conn} do
      conn =
        post(conn, ~p"/rejoindre/invitation-club", %{
          "membre" => %{"name" => "Awa", "email_address" => "awa@exemple.com"}
        })

      assert redirected_to(conn) == ~p"/entrer/code"

      assert_email_sent(
        to: [{"Awa", "awa@exemple.com"}],
        subject: "Votre lien pour entrer dans Club club"
      )
    end

    test "a missing name is said next to the field", %{conn: conn} do
      conn =
        post(conn, ~p"/rejoindre/invitation-club", %{
          "membre" => %{"name" => "", "email_address" => "a@b.fr"}
        })

      assert html_response(conn, 200) =~ "Ce champ est nécessaire."
    end
  end
end
