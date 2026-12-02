defmodule Kora.BienvenueHoteTest do
  @moduledoc """
  D043, D044 : la bienvenue de l'hôte (claim `welcome`). Tant que le membre
  n'est jamais venu, à la synchronisation ou à l'entrée (la première des
  deux), un message privé de l'expéditeur choisi par l'hôte, une fois pour
  toujours.
  """
  use Kora.DataCase, async: false

  import Ecto.Query
  import Kora.Fixtures
  alias Kora.{Accounts, Bienvenue, Direct, Messaging, Repo}
  alias Kora.Accounts.User
  alias Kora.Messaging.{Message, Room}

  @texte "Bonjour Awa,\n\nbienvenue sur Baraza !\nÀ très vite,\nRonel"

  setup do
    account = account_fixture()

    {:ok, ronel} =
      Accounts.enter_from_application(
        account,
        sso_claims(%{
          "sub" => "ronel",
          "email" => "ronel@exemple.com",
          "name" => "Ronel",
          "admin" => true
        })
      )

    %{account: account, ronel: ronel}
  end

  defp claims(extra) do
    sso_claims(
      Map.merge(
        %{"sub" => "adulte-1", "email" => "awa@exemple.com", "name" => "Awa"},
        extra
      )
    )
  end

  defp bienvenue(texte \\ @texte, from \\ "ronel"),
    do: %{"welcome" => %{"from" => from, "text" => texte}}

  defp entrer(account, extra) do
    {:ok, user} = Accounts.enter_from_application(account, claims(extra))
    user
  end

  defp conversation(ronel, membre), do: Repo.get_by(Room, key: Direct.cle(ronel, membre))

  defp messages_prives(account),
    do:
      Repo.aggregate(
        from(m in Message,
          join: r in assoc(m, :room),
          where: r.type == "direct" and r.account_id == ^account.id
        ),
        :count
      )

  test "part à la première entrée, au nom de l'expéditeur, non lu et en tête de la liste",
       %{account: account, ronel: ronel} do
    membre = entrer(account, bienvenue())

    room = conversation(ronel, membre)
    assert [message] = Messaging.list_messages(room)
    assert message.creator_id == ronel.id
    assert message.body == @texte
    assert Repo.reload!(membre).welcomed_at

    assert [premier | _] = Messaging.list_rooms(membre)
    assert premier.id == room.id
    assert premier.unread
    assert premier.interlocuteur.id == ronel.id
    assert Messaging.unread_rooms(membre) >= 1

    # Chez l'expéditeur, son propre message n'est pas un non-lu.
    refute Enum.find(Messaging.list_rooms(ronel), &(&1.id == room.id)).unread
  end

  defp synchroniser(account, extra) do
    {:ok, user} = Accounts.sync_from_application(account, claims(Map.put(extra, "aud", "sync")))
    user
  end

  test "part dès la synchronisation, avant toute venue (D044)", %{
    account: account,
    ronel: ronel
  } do
    membre = synchroniser(account, bienvenue())

    assert is_nil(membre.last_authenticated_at)
    assert [message] = Messaging.list_messages(conversation(ronel, membre))
    assert message.creator_id == ronel.id
    assert message.body == @texte
    assert Repo.reload!(membre).welcomed_at
    assert Messaging.unread_rooms(membre) >= 1
  end

  test "envoyée à la synchronisation : ni à la synchronisation suivante, ni à l'entrée", %{
    account: account,
    ronel: ronel
  } do
    membre = synchroniser(account, bienvenue())
    synchroniser(account, bienvenue())
    synchroniser(account, bienvenue("Un autre texte"))
    entrer(account, bienvenue())
    entrer(account, bienvenue("Encore un autre"))

    assert [_] = Messaging.list_messages(conversation(ronel, membre))
    assert messages_prives(account) == 1
  end

  test "synchronisé sans claim : rien ; la synchronisation ou l'entrée suivante l'envoie", %{
    account: account,
    ronel: ronel
  } do
    membre = synchroniser(account, %{})
    assert is_nil(conversation(ronel, membre))
    assert is_nil(Repo.reload!(membre).welcomed_at)

    synchroniser(account, bienvenue())
    assert [_] = Messaging.list_messages(conversation(ronel, membre))

    autre =
      synchroniser(account, %{"sub" => "adulte-2", "email" => "b@exemple.com"})

    assert messages_prives(account) == 1
    entrer(account, Map.merge(bienvenue(), %{"sub" => "adulte-2", "email" => "b@exemple.com"}))
    assert [_] = Messaging.list_messages(conversation(ronel, autre))
  end

  test "synchronisation avec un expéditeur inconnu : rien, et la synchronisation passe", %{
    account: account
  } do
    assert {:ok, membre} =
             Accounts.sync_from_application(
               account,
               claims(Map.put(bienvenue(@texte, "inconnu"), "aud", "sync"))
             )

    assert membre.id
    assert messages_prives(account) == 0
    assert is_nil(Repo.reload!(membre).welcomed_at)
  end

  test "pas à la synchronisation d'un membre déjà venu", %{account: account, ronel: ronel} do
    membre = entrer(account, %{})
    synchroniser(account, bienvenue())

    assert is_nil(conversation(ronel, membre))
    assert is_nil(Repo.reload!(membre).welcomed_at)
  end

  test "à la synchronisation, la bienvenue de l'instance (D030) ne part pas", %{
    account: account,
    ronel: ronel
  } do
    Application.put_env(:kora, :bienvenue_de, ronel.email_address)
    on_exit(fn -> Application.delete_env(:kora, :bienvenue_de) end)

    sans = synchroniser(account, %{})
    # Refusée (expéditeur inactif) : rien non plus, elle attend l'entrée.
    ronel |> Ecto.Changeset.change(active: false) |> Repo.update!()

    refuse =
      synchroniser(
        account,
        Map.merge(bienvenue(), %{"sub" => "adulte-2", "email" => "b@exemple.com"})
      )

    assert messages_prives(account) == 0
    assert is_nil(Repo.reload!(sans).welcomed_at)
    assert is_nil(Repo.reload!(refuse).welcomed_at)
  end

  test "une seule fois : ni à la deuxième entrée, ni avec un autre texte", %{
    account: account,
    ronel: ronel
  } do
    membre = entrer(account, bienvenue())
    entrer(account, bienvenue())
    entrer(account, bienvenue("Un autre texte"))

    assert [_] = Messaging.list_messages(conversation(ronel, membre))
    assert messages_prives(account) == 1
  end

  test "pas à un membre déjà venu avant que l'hôte ne l'envoie", %{
    account: account,
    ronel: ronel
  } do
    membre = entrer(account, %{})
    entrer(account, bienvenue())

    assert is_nil(conversation(ronel, membre))
    assert is_nil(Repo.reload!(membre).welcomed_at)
  end

  test "expéditeur inconnu, inactif ou le membre lui-même : rien, et l'entrée passe", %{
    account: account,
    ronel: ronel
  } do
    membre = entrer(account, bienvenue(@texte, "inconnu"))
    assert membre.last_authenticated_at

    autre =
      entrer(
        account,
        Map.merge(bienvenue(@texte, "adulte-2"), %{
          "sub" => "adulte-2",
          "email" => "b@exemple.com"
        })
      )

    assert autre.last_authenticated_at

    ronel |> Ecto.Changeset.change(active: false) |> Repo.update!()

    entrer(
      account,
      Map.merge(bienvenue(), %{"sub" => "adulte-3", "email" => "c@exemple.com"})
    )

    assert messages_prives(account) == 0
    assert Repo.aggregate(from(r in Room, where: r.type == "direct"), :count) == 0
    assert Repo.all(from u in User, where: not is_nil(u.welcomed_at)) == []
  end

  test "claim absent ou mal formé : rien, et l'entrée passe", %{account: account} do
    for {extra, i} <-
          Enum.with_index([
            %{},
            %{"welcome" => nil},
            %{"welcome" => "Bonjour"},
            %{"welcome" => %{"from" => "ronel"}},
            %{"welcome" => %{"from" => "ronel", "text" => ""}},
            %{"welcome" => %{"from" => "ronel", "text" => " \n\t "}},
            %{"welcome" => %{"from" => "ronel", "text" => 42}},
            %{"welcome" => %{"from" => 1, "text" => "Bonjour"}}
          ]) do
      membre =
        entrer(account, Map.merge(extra, %{"sub" => "m-#{i}", "email" => "m#{i}@exemple.com"}))

      assert membre.last_authenticated_at, inspect(extra)
    end

    assert messages_prives(account) == 0
  end

  test "texte nettoyé : contrôles retirés sauf les retours à la ligne, coupé à 2000", %{
    account: account,
    ronel: ronel
  } do
    long = "Bonjour\r\nà\tvous\u0007 !\n" <> String.duplicate("é", 3000)
    membre = entrer(account, bienvenue(long))

    [message] = Messaging.list_messages(conversation(ronel, membre))
    assert String.length(message.body) == 2000
    assert String.starts_with?(message.body, "Bonjour\nàvous !\néé")
  end

  test "tient lieu de la bienvenue de l'instance (D030) : un seul message", %{
    account: account,
    ronel: ronel
  } do
    Application.put_env(:kora, :bienvenue_de, ronel.email_address)
    on_exit(fn -> Application.delete_env(:kora, :bienvenue_de) end)

    avec = entrer(account, bienvenue())
    assert [message] = Messaging.list_messages(conversation(ronel, avec))
    assert message.body == @texte

    # Sans claim, l'instance souhaite la sienne, comme avant.
    sans = entrer(account, %{"sub" => "adulte-9", "email" => "n@exemple.com", "name" => "Awa"})
    assert [message] = Messaging.list_messages(conversation(ronel, sans))
    assert message.body =~ "Bonjour Awa"
  end

  test "texte_de_l_hote/1" do
    assert Bienvenue.texte_de_l_hote("  a\r\nb\rc\u0000\n  ") == "a\nb\nc"
  end
end
