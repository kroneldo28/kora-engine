defmodule Kora.InstanceKwemouTest do
  @moduledoc "Baraza, l'instance de Kwemou (D031) : sortie immédiate, mots de l'instance."
  use Kora.DataCase, async: false

  import Kora.Fixtures
  alias Kora.{Emails, Messaging, Wording}
  alias KoraWeb.RoomLive.Show

  setup do
    on_exit(fn ->
      Application.delete_env(:kora, :leaving_grace_days)
      Application.delete_env(:kora, :wording)
    end)

    %{account: account_fixture()}
  end

  defp salon(cle), do: %{"key" => cle, "name" => cle, "position" => 10}

  test "par défaut, un membre garde un mois le salon qu'il quitte (Patrimoware, D015)", %{
    account: account
  } do
    membre = user_fixture(account)
    :ok = Messaging.sync_managed_rooms(membre, [salon("rencontre:a")])
    :ok = Messaging.sync_managed_rooms(membre, [])
    assert Enum.any?(Messaging.list_rooms(membre), &(&1.key == "rencontre:a"))
  end

  test "avec un délai de 0, il sort tout de suite (Kwemou)", %{account: account} do
    Application.put_env(:kora, :leaving_grace_days, 0)
    membre = user_fixture(account)
    :ok = Messaging.sync_managed_rooms(membre, [salon("rencontre:a"), salon("rencontre:b")])
    :ok = Messaging.sync_managed_rooms(membre, [salon("rencontre:b")])
    cles = membre |> Messaging.list_rooms() |> Enum.map(& &1.key)
    refute "rencontre:a" in cles
    assert "rencontre:b" in cles
  end

  test "un salon se retrouve par sa clé, seulement pour ses membres", %{account: account} do
    membre = user_fixture(account)
    autre = user_fixture(account)
    :ok = Messaging.sync_managed_rooms(membre, [salon("rencontre:a")])
    assert is_integer(Messaging.get_room_by_key(membre, "rencontre:a"))
    assert Messaging.get_room_by_key(autre, "rencontre:a") == nil
  end

  test "les mots du lieu viennent de l'instance, « le club » par défaut" do
    assert Emails.wording(:place_in) == "au club"
    Application.put_env(:kora, :wording, place_in: "dans Baraza", the_place: "Baraza")
    assert Emails.wording(:place_in) == "dans Baraza"
    assert Emails.wording(:the_place) == "Baraza"
    assert Emails.wording(:open_label) == "Ouvrir le club"
  end

  test "le mot d'un salon vient de l'instance (D032)" do
    assert Wording.room() == "salon"
    Application.put_env(:kora, :wording, room: "kibaraza", rooms: "kibarazas")
    assert Wording.rooms_title() == "Kibarazas"
    assert Show.titre_salon("Week-end Lyon") == "Kibaraza Week-end Lyon"
  end

  test "les e-mails prennent les couleurs du thème (D032)", %{account: account} do
    membre = user_fixture(account)
    defaut = Emails.sign_in(account, membre, "https://exemple.com", "123456")
    assert defaut.html_body =~ "#0d3b2e"
    refute defaut.html_body =~ "%c:"

    kwemou = %{account | theme: "kwemou", name: "Baraza"}
    email = Emails.sign_in(kwemou, membre, "https://exemple.com", "123456")
    assert email.html_body =~ "#c67139"
    assert email.html_body =~ "#f5ead8"
    refute email.html_body =~ "#0d3b2e"
    refute email.html_body =~ "%c:"
  end
end
