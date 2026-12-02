defmodule Kora.MonogrammesTest do
  @moduledoc """
  D040 : les initiales sans signe, l'initiale dessinée par l'hôte (claim
  `monogram`), et l'infobulle commune à la pastille (D039) et à l'anneau (D020).
  """
  use Kora.DataCase, async: false

  import Kora.Fixtures
  import Phoenix.LiveViewTest

  alias Kora.Accounts
  alias KoraWeb.RoomLive.Bulle

  @monogramme %{
    "letter" => "A",
    "bg" => "#C67139",
    "fg" => "#201e1d",
    "pattern" => "https://kwemou.com/brand/trame-terre.svg"
  }

  setup do
    Application.put_env(:kora, :leaving_grace_days, 0)
    Application.put_env(:kora, :avatar_hosts, ["kwemou.com"])

    on_exit(fn ->
      Application.delete_env(:kora, :leaving_grace_days)
      Application.put_env(:kora, :avatar_hosts, [])
    end)

    %{account: account_fixture()}
  end

  defp entrer(account, extra) do
    {:ok, user} = Accounts.enter_from_application(account, sso_claims(extra))
    user
  end

  describe "les initiales" do
    test "jamais de ponctuation ni de symbole" do
      assert Bulle.initiales("Awa · Famille Diallo") == "A"
      assert Bulle.initiales("Jean Dupont") == "JD"
      assert Bulle.initiales("élodie") == "É"
      assert Bulle.initiales("Awa - Famille Diallo") == "A"
      assert Bulle.initiales("(Kofi) Mensah") == "KM"
      assert Bulle.initiales("· Awa") == "A"
      assert Bulle.initiales("…") == ""
      assert Bulle.initiales("Ancien membre") == "AM"
    end
  end

  describe "le claim « monogram »" do
    test "est enregistré, couleurs en minuscules", %{account: account} do
      user = entrer(account, %{"monogram" => @monogramme})

      assert user.host_monogram == %{
               "letter" => "A",
               "bg" => "#c67139",
               "fg" => "#201e1d",
               "pattern" => "https://kwemou.com/brand/trame-terre.svg"
             }
    end

    test "les couleurs invalides sont ignorées, le reste gardé", %{account: account} do
      for couleur <- ["red", "#fff", "#12345g", "#1234567", "rgb(0,0,0)", 12, "#c67139;x"] do
        user =
          entrer(account, %{"monogram" => %{@monogramme | "bg" => couleur, "fg" => couleur}})

        refute Map.has_key?(user.host_monogram, "bg")
        refute Map.has_key?(user.host_monogram, "fg")
        assert user.host_monogram["letter"] == "A"
      end
    end

    test "une trame hors des hôtes autorisés, ou mal formée, est ignorée", %{account: account} do
      for adresse <- [
            "https://ailleurs.example/trame.svg",
            "http://kwemou.com/brand/trame-terre.svg",
            "https://kwemou.com/brand/trame\").svg",
            "https://kwemou.com/brand/trame terre.svg",
            "https://kwemou.com.evil.example/trame.svg",
            "javascript:alert(1)",
            "https://kwemou.com/" <> String.duplicate("a", 600)
          ] do
        user = entrer(account, %{"monogram" => %{@monogramme | "pattern" => adresse}})
        refute Map.has_key?(user.host_monogram, "pattern"), adresse
        assert user.host_monogram["bg"] == "#c67139"
      end
    end

    test "une lettre qui n'en est pas laisse les initiales de Kora", %{account: account} do
      for lettre <- ["ABC", "·", "A·", "1", "", " ", "<b>", 3] do
        user = entrer(account, %{"monogram" => %{@monogramme | "letter" => lettre}})
        refute Map.has_key?(user.host_monogram, "letter"), inspect(lettre)
      end

      assert entrer(account, %{"monogram" => %{@monogramme | "letter" => "Éa"}}).host_monogram[
               "letter"
             ] == "Éa"
    end

    test "absent, null ou vide, il efface celui d'avant", %{account: account} do
      for valeur <- [:absent, nil, %{}, "A", %{"letter" => "!!", "bg" => "rouge"}] do
        entrer(account, %{"monogram" => @monogramme})

        extra = if valeur == :absent, do: %{}, else: %{"monogram" => valeur}
        assert is_nil(entrer(account, extra).host_monogram)
      end
    end

    test "l'effacement du membre le retire", %{account: account} do
      entrer(account, %{"monogram" => @monogramme})
      {:ok, user} = Accounts.erase_from_application(account, "profil-1")
      assert is_nil(user.host_monogram)
    end
  end

  describe "le rendu" do
    setup %{account: account} do
      %{user: user_fixture(account, %{"name" => "Awa · Famille Diallo"})}
    end

    test "sans photo, la lettre de l'hôte, ses couleurs et sa trame", %{user: user} do
      user = %{user | host_monogram: %{@monogramme | "bg" => "#c67139"}}
      html = render_component(&Bulle.avatar/1, user: user)

      assert html =~ ~s(data-monogramme="hote")
      assert html =~ "font-heading"
      assert html =~ "background-color: #c67139; color: #201e1d"
      assert html =~ "url(&quot;https://kwemou.com/brand/trame-terre.svg&quot;)"
      assert html =~ "background-size: 86%"
      assert html =~ ~r/>\s*A\s*</
    end

    test "un champ manquant reprend celui de Kora", %{user: user} do
      html =
        render_component(&Bulle.avatar/1, user: %{user | host_monogram: %{"bg" => "#c67139"}})

      assert html =~ "background-color: #c67139; color: #ffffff"
      assert html =~ ~r/>\s*A\s*</
      refute html =~ "background-image"
    end

    test "sans monogramme, les initiales du nom, sans le point médian", %{user: user} do
      html = render_component(&Bulle.avatar/1, user: user)
      refute html =~ "data-monogramme"
      assert html =~ ~r/>\s*A\s*</
      refute html =~ "A·"
    end

    test "avec une photo, pas de monogramme", %{user: user} do
      user = %{user | host_monogram: @monogramme, avatar_key: "avatars/x", avatar_version: "1"}
      html = render_component(&Bulle.avatar/1, user: user)
      assert html =~ "<img"
      refute html =~ "data-monogramme"
    end
  end

  describe "l'infobulle" do
    setup %{account: account} do
      %{user: user_fixture(account, %{"name" => "Awa"})}
    end

    test "alignée à gauche de la photo, passe à la ligne, jamais coupée", %{user: user} do
      user = %{user | host_badge_kind: "ambassador", host_badge_label: "Ambassadeur de France"}
      html = render_component(&Bulle.avatar/1, user: user)

      assert html =~ "data-infobulle"
      assert html =~ "left-0"
      assert html =~ "max-w-48"
      assert html =~ "whitespace-normal"
      refute html =~ "-translate-x-1/2 rounded-field"
      refute html =~ "whitespace-nowrap"
      refute html =~ "title="
    end

    test "l'anneau de contribution a la même infobulle, sans title", %{user: user} do
      html = render_component(&Bulle.avatar/1, user: user, badge: :or)

      assert html =~ "data-infobulle"
      assert html =~ "Membre le plus actif la semaine passée"
      assert html =~ ~s(aria-label="Awa — Membre le plus actif la semaine passée")
      assert html =~ ~s(role="img")
      refute html =~ "title="
    end

    test "pastille et anneau : les deux dans la même infobulle", %{user: user} do
      user = %{user | host_badge_kind: "organizer", host_badge_label: "Organise des rencontres"}
      html = render_component(&Bulle.avatar/1, user: user, badge: :equipe)

      [infobulle] = Regex.run(~r/data-infobulle.*?<\/span>\s*<\/span>/s, html)
      assert infobulle =~ "Organise des rencontres"
      assert infobulle =~ Kora.Badges.label(:equipe)
      refute html =~ "title="
    end
  end
end
