defmodule KoraWeb.MembersLiveTest do
  use KoraWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Kora.Fixtures

  setup %{conn: conn} do
    account = account_fixture()

    %{
      account: account,
      member: user_fixture(account, %{"name" => "Awa"}),
      conn: %{conn | host: "club.lvh.me"}
    }
  end

  test "administrators see every member", %{conn: conn, account: account} do
    {:ok, _view, html} = live(sign_in(conn, admin_fixture(account)), ~p"/membres")
    assert html =~ "Awa"
    assert html =~ "2 membres."
    # The default theme keeps its words (lot 8: nothing changes for Baraza).
    refute html =~ "équipe comprise"
    # Shown where the messages are: the rooms stay on the side (D018).
    assert html =~ "Vos retours"
    assert html =~ "à sa première visite du club"
  end

  test "members do not", %{conn: conn, member: member} do
    assert {:error, {:live_redirect, %{to: "/salons"}}} =
             live(sign_in(conn, member), ~p"/membres")
  end

  describe "in the patrimoware theme (lot 7)" do
    setup %{account: account} do
      %{account: account |> Ecto.Changeset.change(theme: "patrimoware") |> Kora.Repo.update!()}
    end

    test "an administrator finds Membres and Statistiques as tabs under the title", %{
      conn: conn,
      account: account
    } do
      {:ok, _view, html} = live(sign_in(conn, admin_fixture(account)), ~p"/salons")
      assert html =~ ~s(id="onglets-club")
      assert html =~ ~s(href="/membres")
      assert html =~ ~s(href="/statistiques")
    end

    test "each page says what it counts (lot 8, écart 20)", %{conn: conn, account: account} do
      admin = admin_fixture(account)
      {:ok, _view, html} = live(sign_in(conn, admin), ~p"/membres")
      assert html =~ "2 membres, équipe comprise."

      {:ok, _view, html} = live(sign_in(conn, admin), ~p"/statistiques")
      assert html =~ "Membres, hors équipe"
    end

    test "a member sees neither the tabs nor the links", %{conn: conn, member: member} do
      {:ok, _view, html} = live(sign_in(conn, member), ~p"/salons")
      refute html =~ ~s(id="onglets-club")
      refute html =~ ~s(href="/membres")
      refute html =~ ~s(href="/statistiques")
      # Their archived rooms stay theirs to reread (D035).
      assert html =~ ~s(href="/salons-en-veille")
    end
  end

  test "someone who came from the host has no sign-out of their own in the club", %{
    conn: conn,
    account: account
  } do
    {:ok, from_host} = Kora.Accounts.enter_from_application(account, sso_claims())
    {:ok, _view, html} = live(sign_in(conn, from_host), ~p"/reglages")
    refute html =~ "Sortir sur cet appareil"
  end

  test "settings open beside the rooms and save there", %{conn: conn, member: member} do
    {:ok, view, html} = live(sign_in(conn, member), ~p"/reglages")
    assert html =~ "Vos retours"

    html =
      view
      |> form("#reglages", reglages: %{name: "Awa K.", notify_by_email: "false"})
      |> render_submit()

    assert html =~ "Awa K."
    refute Kora.Repo.reload!(member).notify_by_email
  end
end
