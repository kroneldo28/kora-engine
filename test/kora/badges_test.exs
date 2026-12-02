defmodule Kora.BadgesTest do
  use Kora.DataCase, async: false

  import Kora.Fixtures

  alias Kora.{Badges, Messaging}

  setup do
    account = account_fixture()
    %{account: account, room: room_of(user_fixture(account, %{"name" => "Amorce"}))}
  end

  defp ecrire(user, room, combien, quand) do
    for i <- 1..combien do
      {:ok, m} =
        Messaging.create_message(user, room, %{
          "body" => "m#{i}",
          "client_message_id" => Ecto.UUID.generate()
        })

      m |> Ecto.Changeset.change(inserted_at: usec(quand)) |> Kora.Repo.update!()
    end
  end

  defp usec(date), do: %{date | microsecond: {0, 6}}

  test "les trois qui ont le plus écrit la semaine passée portent or, argent et bronze", %{
    account: account,
    room: room
  } do
    now = DateTime.utc_now()
    {debut, _fin} = Badges.last_week(now)
    semaine_passee = DateTime.add(debut, 2, :day)

    [awa, ben, cle, dia] =
      for nom <- ~w(Awa Ben Cle Dia), do: user_fixture(account, %{"name" => nom})

    ecrire(awa, room, 6, semaine_passee)
    ecrire(ben, room, 5, semaine_passee)
    ecrire(cle, room, 4, semaine_passee)
    # Deux messages seulement : pas de médaille pour si peu.
    ecrire(dia, room, 2, semaine_passee)

    badges = Badges.map(account, now)
    assert badges[awa.id] == :or
    assert badges[ben.id] == :argent
    assert badges[cle.id] == :bronze
    refute badges[dia.id]
  end

  test "cette semaine ne compte pas : le classement est fixe jusqu'au lundi", %{
    account: account,
    room: room
  } do
    now = DateTime.utc_now()
    awa = user_fixture(account, %{"name" => "Awa"})
    ecrire(awa, room, 9, now)
    refute Badges.map(account, now)[awa.id]
  end

  test "l'équipe porte son propre anneau", %{account: account} do
    admin = admin_fixture(account)
    assert Badges.map(account)[admin.id] == :equipe
    assert Badges.label(:equipe) == "admin du club"
  end

  test "l'équipe ne concourt pas : le podium revient aux membres, l'admin garde son anneau (D026)",
       %{account: account, room: room} do
    now = DateTime.utc_now()
    {debut, _} = Badges.last_week(now)
    jour = DateTime.add(debut, 1, :day)
    admin = admin_fixture(account)
    awa = user_fixture(account, %{"name" => "Awa"})
    ecrire(admin, room, 9, jour)
    ecrire(awa, room, 4, jour)

    badges = Badges.map(account, now)
    assert badges[admin.id] == :equipe
    assert badges[awa.id] == :or
  end

  test "les rangs se disent sans genre", _ do
    assert Badges.label(:or) == "Membre le plus actif la semaine passée"
    assert Badges.label(:argent) == "2e membre le plus actif la semaine passée"
    assert Badges.label(:bronze) == "3e membre le plus actif la semaine passée"
  end
end
