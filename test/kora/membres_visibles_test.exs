defmodule Kora.MembresVisiblesTest do
  @moduledoc """
  Les membres visibles dès l'entrée (D036) : le champ `members_visible` de
  chaque salon du laissez-passer. Vrai, les membres actifs du salon se voient
  sans avoir écrit — panneau, mentions, messages privés ; absent ou faux, la
  règle de D015 ne change pas : on découvre quelqu'un quand il écrit.
  """
  use Kora.DataCase, async: false

  import Kora.Fixtures
  alias Kora.{Accounts, Direct, Messaging, Repo, Sso}
  alias Kora.Messaging.Room

  @secret "secret-de-test-assez-long-pour-hmac"

  setup do
    on_exit(fn -> Application.delete_env(:kora, :leaving_grace_days) end)
    %{account: account_fixture()}
  end

  defp salon(cle, extra \\ %{}),
    do: Map.merge(%{"key" => cle, "name" => "Salon #{cle}", "position" => 10}, extra)

  defp visible(cle), do: salon(cle, %{"members_visible" => true})

  defp entrer(account, sub, name, rooms) do
    {:ok, user} =
      Accounts.enter_from_application(
        account,
        sso_claims(%{
          "sub" => sub,
          "email" => "#{sub}@exemple.com",
          "name" => name,
          "rooms" => rooms
        })
      )

    user
  end

  defp salon_par_cle(account, cle), do: Repo.get_by!(Room, account_id: account.id, key: cle)

  defp ids(users), do: users |> Enum.map(& &1.id) |> Enum.sort()

  describe "le champ « members_visible » du laissez-passer" do
    test "un booléen est accepté, absent aussi", %{account: _} do
      for rooms <- [[visible("rencontre:a")], [salon("pays:FR", %{"members_visible" => false})]] do
        token = sso_claims(%{"rooms" => rooms}) |> Sso.encode(@secret)
        assert {:ok, _} = Sso.verify(token, @secret)
      end
    end

    test "une autre valeur refuse le laissez-passer", %{account: _} do
      token =
        sso_claims(%{"rooms" => [salon("rencontre:a", %{"members_visible" => "oui"})]})
        |> Sso.encode(@secret)

      assert Sso.verify(token, @secret) == {:error, :malformed}
    end

    test "le réglage est posé sur le salon et suit le dernier laissez-passer", %{
      account: account
    } do
      awa = entrer(account, "awa", "Awa", [visible("rencontre:a")])
      assert salon_par_cle(account, "rencontre:a").members_visible

      entrer(account, awa.external_id, "Awa", [salon("rencontre:a")])
      refute salon_par_cle(account, "rencontre:a").members_visible
    end
  end

  describe "un salon aux membres visibles" do
    setup %{account: account} do
      awa = entrer(account, "awa", "Awa", [visible("rencontre:a")])
      paul = entrer(account, "paul", "Paul", [visible("rencontre:a")])
      %{awa: awa, paul: paul, room: salon_par_cle(account, "rencontre:a")}
    end

    test "chacun y est visible des autres sans avoir écrit", %{awa: awa, paul: paul, room: room} do
      assert Direct.visible?(awa, paul)
      assert Direct.visible?(paul, awa)
      assert ids(Messaging.room_participants(room, awa)) == ids([awa, paul])
    end

    test "chacun s'y nomme par @ sans avoir écrit", %{awa: awa, paul: paul, room: room} do
      assert paul.id in ids(Messaging.nommables(room))

      {:ok, message} =
        Messaging.create_message(awa, room, %{
          "body" => "Bonjour @Paul",
          "client_message_id" => Ecto.UUID.generate()
        })

      assert [%{id: id}] = Messaging.mentionnes(message.body, room, awa.id)
      assert id == paul.id
    end

    test "on peut s'écrire en privé, dans le respect des blocages et des refus", %{
      awa: awa,
      paul: paul
    } do
      assert Direct.peut_ecrire(awa, paul) == :ok

      :ok = Direct.bloquer(paul, awa)
      assert Direct.peut_ecrire(awa, paul) == {:error, :bloque}
      :ok = Direct.debloquer(paul, awa)

      {:ok, paul} = Accounts.update_settings(paul, %{"accepts_direct_messages" => "false"})
      assert Direct.peut_ecrire(awa, paul) == {:error, :refuse}
    end

    test "un salon archivé garde son réglage", %{account: account, awa: awa, paul: paul} do
      entrer(account, awa.external_id, "Awa", [
        salon("rencontre:a", %{"archived" => true, "members_visible" => true})
      ])

      room = salon_par_cle(account, "rencontre:a")
      assert Room.archived?(room) and room.members_visible
      assert Direct.visible?(awa, paul)
    end

    test "qui en sort n'est plus visible par ce salon", %{account: account, awa: awa, paul: paul} do
      Application.put_env(:kora, :leaving_grace_days, 0)
      entrer(account, paul.external_id, "Paul", [])
      refute Direct.visible?(awa, paul)
    end
  end

  describe "sans le réglage, la règle de D015" do
    test "sans la clé, un membre silencieux reste invisible", %{account: account} do
      awa = entrer(account, "awa", "Awa", [salon("pays:FR")])
      paul = entrer(account, "paul", "Paul", [salon("pays:FR")])
      room = salon_par_cle(account, "pays:FR")

      refute room.members_visible
      refute Direct.visible?(awa, paul)
      assert Direct.peut_ecrire(awa, paul) == {:error, :invisible}
      refute paul.id in ids(Messaging.nommables(room))
      assert ids(Messaging.room_participants(room, awa)) == ids([awa])

      # Il apparaît en écrivant, comme avant.
      {:ok, _} =
        Messaging.create_message(paul, room, %{
          "body" => "Bonjour",
          "client_message_id" => Ecto.UUID.generate()
        })

      assert Direct.visible?(awa, paul)
      assert paul.id in ids(Messaging.nommables(room))
    end

    test "deux membres qui ne partagent qu'un salon members_visible faux restent invisibles",
         %{account: account} do
      awa =
        entrer(account, "awa", "Awa", [
          salon("ville:lyon", %{"members_visible" => false}),
          visible("rencontre:a")
        ])

      paul =
        entrer(account, "paul", "Paul", [
          salon("ville:lyon", %{"members_visible" => false}),
          visible("rencontre:b")
        ])

      refute Direct.visible?(awa, paul)
      refute Direct.visible?(paul, awa)
      refute paul.id in ids(Messaging.nommables(salon_par_cle(account, "ville:lyon")))
    end
  end
end
