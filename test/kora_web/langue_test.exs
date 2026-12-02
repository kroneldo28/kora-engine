defmodule KoraWeb.LangueTest do
  @moduledoc "L'interface dans la langue du membre (D033)."
  use KoraWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Kora.Fixtures

  alias Kora.{Accounts, Emails, Sso, Wording}
  alias KoraWeb.RoomLive.Fil

  @secret "secret-de-test-assez-long-pour-hmac"

  setup do
    Application.put_env(:kora, :sso_secret, @secret)

    on_exit(fn ->
      Application.put_env(:kora, :sso_secret, nil)
      Application.delete_env(:kora, :wording)
    end)

    %{account: account_fixture()}
  end

  defp en_langue(user, lang),
    do: user |> Ecto.Changeset.change(lang: lang) |> Kora.Repo.update!()

  describe "le claim « lang » du laissez-passer" do
    test "donne la langue de l'interface", %{account: account} do
      {:ok, user} = Accounts.enter_from_application(account, sso_claims(%{"lang" => "de"}))
      assert user.lang == "de"
      # Sans « locale », les noms de salons suivent « lang ».
      assert user.locale == "de"
    end

    test "absent, le français ; puis la langue déjà donnée reste", %{account: account} do
      {:ok, user} = Accounts.enter_from_application(account, sso_claims())
      assert user.lang == "fr"
      assert user.locale == "fr"

      {:ok, _} = Accounts.enter_from_application(account, sso_claims(%{"lang" => "it"}))
      {:ok, user} = Accounts.enter_from_application(account, sso_claims())
      assert user.lang == "it"
    end

    test "une valeur inconnue est ignorée", %{account: account} do
      {:ok, user} = Accounts.enter_from_application(account, sso_claims(%{"lang" => "es"}))
      assert user.lang == "fr"
      {:ok, user} = Accounts.enter_from_application(account, sso_claims(%{"lang" => 3}))
      assert user.lang == "fr"
    end

    test "« locale » garde la main sur le nom des salons (D011)", %{account: account} do
      {:ok, user} =
        Accounts.enter_from_application(account, sso_claims(%{"lang" => "en", "locale" => "de"}))

      assert {user.lang, user.locale} == {"en", "de"}
    end

    test "de bout en bout : le laissez-passer ouvre une page en anglais", %{conn: conn} do
      token = sso_claims(%{"lang" => "en"}) |> Sso.encode(@secret)
      conn = post(%{conn | host: "club.lvh.me"}, ~p"/sso", %{"token" => token})
      html = html_response(get(recycle(conn), ~p"/salons"), 200)
      assert html =~ ~s(<html lang="en")
      assert html =~ "Choose a room."
      refute html =~ "Choisissez un salon."
    end
  end

  describe "les pages" do
    test "en allemand pour un membre germanophone", %{account: account} do
      user = account |> user_fixture() |> en_langue("de")
      conn = build_conn() |> Map.put(:host, "club.lvh.me") |> sign_in(user)

      assert html_response(get(conn, ~p"/salons"), 200) =~ ~s(<html lang="de")

      {:ok, _view, html} = live(conn, ~p"/reglages")
      assert html =~ "Einstellungen"
      refute html =~ "Réglages"
    end

    test "en français, comme avant, pour les autres", %{account: account} do
      user = user_fixture(account)
      conn = build_conn() |> Map.put(:host, "club.lvh.me") |> sign_in(user)

      assert html_response(get(conn, ~p"/salons"), 200) =~ ~s(<html lang="fr")

      {:ok, _view, html} = live(conn, ~p"/reglages")
      assert html =~ "Réglages"
      refute html =~ "Einstellungen"
    end

    test "la page de connexion, sans membre, reste en français", %{conn: conn} do
      html = html_response(get(%{conn | host: "club.lvh.me"}, ~p"/entrer"), 200)
      assert html =~ ~s(<html lang="fr")
    end
  end

  describe "les e-mails" do
    test "partent dans la langue du destinataire", %{account: account} do
      membre = account |> user_fixture(%{"name" => "Giulia"}) |> en_langue("it")
      email = Emails.sign_in(account, membre, "https://exemple.com/lien", "123456")
      assert email.subject =~ "Club club"
      refute email.subject =~ "Votre lien"
      assert email.html_body =~ ~s(<html lang="it")
      assert email.text_body =~ "Giulia"
      # Le processus qui envoie garde sa langue.
      assert Kora.Locale.current() == "fr"
    end

    test "en français par défaut", %{account: account} do
      membre = user_fixture(account)
      email = Emails.sign_in(account, membre, "https://exemple.com/lien", "123456")
      assert email.subject == "Votre lien pour entrer dans Club club"
      assert email.html_body =~ ~s(<html lang="fr")
    end
  end

  describe "les mots de l'instance" do
    test "Patrimoware, en français, ne change pas" do
      assert Wording.get(:place_in) == "au club"
      assert Wording.room() == "salon"
    end

    test "chaque langue a son article" do
      Gettext.with_locale(KoraWeb.Gettext, "de", fn ->
        assert Wording.get(:place_in) == "im Club"
        assert Wording.room() == "Raum"
      end)

      Application.put_env(:kora, :wording,
        place_in: "dans Baraza",
        room: "kibaraza",
        rooms: "kibarazas"
      )

      Gettext.with_locale(KoraWeb.Gettext, "it", fn ->
        assert Wording.get(:place_in) == "su Baraza"
        assert Wording.room() == "kibaraza"
        assert Wording.rooms_title() == "Kibarazas"
      end)

      Gettext.with_locale(KoraWeb.Gettext, "en", fn ->
        assert Wording.get(:place_in) == "in Baraza"
      end)

      assert Wording.get(:place_in) == "dans Baraza"
    end

    test "les mots de Baraza (deploy/kwemou) sont traduits dans chaque langue" do
      compose = File.read!("deploy/kwemou/docker-compose.yml")

      mots =
        Regex.scan(
          ~r/KORA_(?:PLACE_IN|OPEN_LABEL|ADMIN_LABEL|THE_PLACE|OF_THE_PLACE): (.+)$/m,
          compose,
          capture: :all_but_first
        )
        |> List.flatten()
        |> Enum.map(&String.trim/1)

      assert length(mots) == 5

      for lang <- ~w(en de it), mot <- mots do
        traduit =
          Gettext.with_locale(KoraWeb.Gettext, lang, fn ->
            Gettext.dgettext(KoraWeb.Gettext, "wording", mot)
          end)

        assert traduit != mot or mot == "Baraza", "« #{mot} » sans traduction en #{lang}"
      end
    end
  end

  describe "les dates" do
    test "jours et mois dans la langue du lecteur" do
      date = ~D[2026-09-14]
      today = ~D[2026-10-10]
      assert Fil.day_label(date, today) == "lundi 14 septembre"
      assert Fil.numeric_date(date) == "14/09/2026"

      Gettext.with_locale(KoraWeb.Gettext, "de", fn ->
        assert Fil.day_label(date, today) == "Montag, 14. September"
        assert Fil.numeric_date(date) == "14.09.2026"
        assert Fil.day_label(today, today) == "Heute"
      end)

      Gettext.with_locale(KoraWeb.Gettext, "en", fn ->
        assert Fil.day_label(date, today) == "Monday 14 September"
      end)

      Gettext.with_locale(KoraWeb.Gettext, "it", fn ->
        assert Fil.day_label(~D[2025-09-14], today) == "domenica 14 settembre 2025"
      end)
    end
  end

  test "aucun texte vide dans les traductions" do
    for lang <- ~w(en de it), domain <- ~w(default wording) do
      po = Expo.PO.parse_file!("priv/gettext/#{lang}/LC_MESSAGES/#{domain}.po")

      for message <- po.messages do
        strings =
          case message do
            %Expo.Message.Singular{msgstr: s} -> [IO.iodata_to_binary(s)]
            %Expo.Message.Plural{msgstr: m} -> Enum.map(Map.values(m), &IO.iodata_to_binary/1)
          end

        assert Enum.all?(strings, &(&1 != "")),
               "#{lang}/#{domain} : « #{IO.iodata_to_binary(message.msgid)} » sans traduction"
      end
    end
  end
end
