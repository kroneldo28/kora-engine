defmodule Kora.PastillesStatutTest do
  @moduledoc """
  D039 : la pastille de statut que l'hôte donne à un membre (clé `badge` du
  laissez-passer), enregistrée à chaque entrée et montrée sur sa photo.
  """
  use Kora.DataCase, async: false

  import Kora.Fixtures
  import Phoenix.LiveViewTest

  alias Kora.{Accounts, Sso}
  alias KoraWeb.RoomLive.Bulle

  @secret "secret-de-test-assez-long-pour-hmac"

  setup do
    on_exit(fn -> Application.delete_env(:kora, :leaving_grace_days) end)
    Application.put_env(:kora, :leaving_grace_days, 0)
    %{account: account_fixture()}
  end

  defp entrer(account, extra) do
    {:ok, user} = Accounts.enter_from_application(account, sso_claims(extra))
    user
  end

  @organise %{"kind" => "organizer", "label" => "Organise des rencontres"}

  describe "le laissez-passer" do
    test "la pastille est enregistrée", %{account: account} do
      user = entrer(account, %{"badge" => @organise})
      assert user.host_badge_kind == "organizer"
      assert user.host_badge_label == "Organise des rencontres"

      user =
        entrer(account, %{
          "badge" => %{"kind" => "ambassador", "label" => "Ambassadeur de France"}
        })

      assert {user.host_badge_kind, user.host_badge_label} ==
               {"ambassador", "Ambassadeur de France"}
    end

    test "absente ou null, elle efface celle d'avant", %{account: account} do
      entrer(account, %{"badge" => @organise})
      user = entrer(account, %{})
      assert {user.host_badge_kind, user.host_badge_label} == {nil, nil}

      entrer(account, %{"badge" => @organise})
      user = entrer(account, %{"badge" => nil})
      assert {user.host_badge_kind, user.host_badge_label} == {nil, nil}
    end

    test "un genre inconnu, un texte absent ou vide sont ignorés, sans refuser l'entrée",
         %{account: account} do
      entrer(account, %{"badge" => @organise})

      for badge <- [
            %{"kind" => "president", "label" => "Président"},
            %{"kind" => "organizer"},
            %{"kind" => "organizer", "label" => "   "},
            %{"kind" => "organizer", "label" => 12},
            "organizer"
          ] do
        token = sso_claims(%{"badge" => badge}) |> Sso.encode(@secret)
        assert {:ok, claims} = Sso.verify(token, @secret)
        user = entrer(account, claims)
        assert {user.host_badge_kind, user.host_badge_label} == {nil, nil}
      end
    end

    test "le texte est coupé à 80 caractères, sans caractère de contrôle", %{account: account} do
      long = String.duplicate("é", 100)
      user = entrer(account, %{"badge" => %{"kind" => "organizer", "label" => long}})
      assert String.length(user.host_badge_label) == 80

      user =
        entrer(account, %{
          "badge" => %{"kind" => "organizer", "label" => " Organise\n\tdes  rencontres\u0007 "}
        })

      assert user.host_badge_label == "Organise des rencontres"
    end

    test "l'effacement du membre retire sa pastille", %{account: account} do
      entrer(account, %{"badge" => @organise})
      {:ok, user} = Accounts.erase_from_application(account, "profil-1")
      assert {user.host_badge_kind, user.host_badge_label} == {nil, nil}
    end
  end

  describe "la photo" do
    setup %{account: account} do
      %{user: user_fixture(account, %{"name" => "Awa"})}
    end

    test "porte la pastille, son infobulle et son nom accessible", %{user: user} do
      user = %{user | host_badge_kind: "organizer", host_badge_label: "Organise des rencontres"}
      html = render_component(&Bulle.avatar/1, user: user)

      assert html =~ ~s(data-pastille="calendrier")
      assert html =~ "#3d472b"
      assert html =~ ~s(aria-label="Awa — Organise des rencontres")
      assert html =~ ~s(role="img")
      assert html =~ "group-hover/avatar:visible"
      refute html =~ "title="

      ambassadeur = %{user | host_badge_kind: "ambassador", host_badge_label: "Ambassadeur"}
      html = render_component(&Bulle.avatar/1, user: ambassadeur)
      assert html =~ ~s(data-pastille="medaille")
      assert html =~ "#8c491a"
    end

    test "le texte de l'hôte est échappé", %{user: user} do
      user = %{user | host_badge_kind: "organizer", host_badge_label: "<b>Orga</b>"}
      html = render_component(&Bulle.avatar/1, user: user)
      refute html =~ "<b>Orga</b>"
      assert html =~ "&lt;b&gt;Orga&lt;/b&gt;"
    end

    test "sous 32 px, un point sans icône", %{user: user} do
      user = %{user | host_badge_kind: "organizer", host_badge_label: "Organise des rencontres"}
      html = render_component(&Bulle.avatar/1, user: user, taille: :mini)
      assert html =~ "data-pastille"
      refute html =~ "<svg"

      assert render_component(&Bulle.avatar/1, user: user, taille: :grand) =~ "<svg"
    end

    test "sans pastille, rien ne change", %{user: user} do
      html = render_component(&Bulle.avatar/1, user: user)
      refute html =~ "data-pastille"
      refute html =~ "aria-label"

      user = %{user | host_badge_kind: "president", host_badge_label: "Président"}
      refute render_component(&Bulle.avatar/1, user: user) =~ "data-pastille"
    end
  end
end
