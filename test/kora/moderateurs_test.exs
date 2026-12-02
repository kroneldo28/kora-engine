defmodule Kora.ModerateursTest do
  @moduledoc """
  D037 : la description d'un salon tenue par l'hôte (clé `description`), les
  modérateurs par salon (clé `moderator`), et le teint des émojis.
  """
  use Kora.DataCase, async: false

  import Kora.Fixtures
  alias Kora.{Accounts, Direct, Messaging, Repo, Sso}
  alias Kora.Messaging.{Emojis, Membership, Room}

  @secret "secret-de-test-assez-long-pour-hmac"

  setup do
    on_exit(fn ->
      Application.delete_env(:kora, :leaving_grace_days)
      Application.delete_env(:kora, :default_skin_tone)
    end)

    Application.put_env(:kora, :leaving_grace_days, 0)
    %{account: account_fixture()}
  end

  defp salon(cle, extra \\ %{}),
    do: Map.merge(%{"key" => cle, "name" => "Rencontre #{cle}", "position" => 10}, extra)

  defp entrer(account, sub, rooms, extra \\ %{}) do
    {:ok, user} =
      Accounts.enter_from_application(
        account,
        sso_claims(
          Map.merge(%{"sub" => sub, "email" => "#{sub}@exemple.com", "rooms" => rooms}, extra)
        )
      )

    user
  end

  defp salon_par_cle(account, cle), do: Repo.get_by!(Room, account_id: account.id, key: cle)

  defp ecrire(user, room, body \\ "Bonjour") do
    {:ok, message} =
      Messaging.create_message(user, room, %{
        "body" => body,
        "client_message_id" => Ecto.UUID.generate()
      })

    message
  end

  defp valide?(rooms) do
    token = sso_claims(%{"rooms" => rooms}) |> Sso.encode(@secret)
    match?({:ok, _}, Sso.verify(token, @secret))
  end

  describe "le laissez-passer" do
    test "description (texte ou null) et moderator (booléen) sont acceptés, absents aussi" do
      assert valide?([salon("a")])
      assert valide?([salon("a", %{"description" => "Sortie au parc", "moderator" => true})])
      assert valide?([salon("a", %{"description" => nil, "moderator" => false})])
      assert valide?([salon("a", %{"description" => "x", "descriptions" => %{"en" => "y"}})])
    end

    test "un autre type refuse le laissez-passer" do
      refute valide?([salon("a", %{"description" => 12})])
      refute valide?([salon("a", %{"moderator" => "oui"})])
      refute valide?([salon("a", %{"descriptions" => "en"})])
    end
  end

  describe "la description tenue par l'hôte" do
    test "présente : posée, remplacée par le dernier laissez-passer, plus modifiable", %{
      account: account
    } do
      admin = entrer(account, "admin", [], %{"admin" => true})
      awa = entrer(account, "awa", [salon("r:1", %{"description" => "  Pique-nique  "})])
      room = salon_par_cle(account, "r:1")
      assert room.description == "Pique-nique"
      assert room.description_by_host

      # Refusé côté serveur, à l'équipe comme à tous.
      assert Messaging.update_description(admin, room, "Autre chose") ==
               {:error, :host_description}

      assert salon_par_cle(account, "r:1").description == "Pique-nique"

      entrer(account, awa.external_id, [salon("r:1", %{"description" => "Pique-nique au parc"})])
      assert salon_par_cle(account, "r:1").description == "Pique-nique au parc"

      # null : plus de description, toujours tenue par l'hôte.
      entrer(account, awa.external_id, [salon("r:1", %{"description" => nil})])
      room = salon_par_cle(account, "r:1")
      assert is_nil(room.description)
      assert room.description_by_host
    end

    test "absente : celle de l'équipe reste, et se modifie (D016)", %{account: account} do
      admin = entrer(account, "admin", [], %{"admin" => true})
      awa = entrer(account, "awa", [salon("r:1")])
      room = salon_par_cle(account, "r:1")
      refute room.description_by_host
      assert {:ok, _} = Messaging.update_description(admin, room, "Écrite par l'équipe")

      entrer(account, awa.external_id, [salon("r:1")])
      assert salon_par_cle(account, "r:1").description == "Écrite par l'équipe"

      # L'hôte la reprend, puis la rend : son dernier texte reste, modifiable.
      entrer(account, awa.external_id, [salon("r:1", %{"description" => "De l'hôte"})])
      entrer(account, awa.external_id, [salon("r:1")])
      room = salon_par_cle(account, "r:1")
      assert room.description == "De l'hôte"
      refute room.description_by_host
      assert {:ok, _} = Messaging.update_description(admin, room, "Reprise")
    end

    test "coupée proprement, en texte brut, traduite comme le nom", %{account: account} do
      longue = String.duplicate("mot ", 80) <> "<b>fin</b>"

      entrer(account, "awa", [
        salon("r:1", %{
          "description" => longue,
          "descriptions" => %{"en" => "Picnic", "de" => nil}
        })
      ])

      room = salon_par_cle(account, "r:1")
      assert String.length(room.description) <= 200
      assert String.ends_with?(room.description, "mot…")
      assert room.translations["en"]["description"] == "Picnic"
      refute Map.has_key?(room.translations, "de")
      assert Room.localize(room, "en").description == "Picnic"

      assert Messaging.host_description("<b>gras</b>\u0007\n\n\n\nsuite") ==
               "<b>gras</b>\n\nsuite"

      assert Messaging.host_description("   ") == nil
    end
  end

  describe "les modérateurs" do
    setup %{account: account} do
      admin = entrer(account, "admin", [], %{"admin" => true})

      orga =
        entrer(account, "orga", [salon("r:1", %{"moderator" => true}), salon("r:2")])

      awa = entrer(account, "awa", [salon("r:1"), salon("r:2")])

      %{
        admin: admin,
        orga: orga,
        awa: awa,
        r1: salon_par_cle(account, "r:1"),
        r2: salon_par_cle(account, "r:2")
      }
    end

    test "le rôle est posé sur l'appartenance et suit chaque laissez-passer", %{
      account: account,
      orga: orga,
      r1: r1,
      r2: r2
    } do
      assert Messaging.moderator?(orga, r1.id)
      refute Messaging.moderator?(orga, r2.id)
      assert Messaging.moderator_ids(r1) == MapSet.new([orga.id])

      entrer(account, orga.external_id, [salon("r:1"), salon("r:2")])
      refute Messaging.moderator?(orga, r1.id)
      refute Repo.get_by!(Membership, room_id: r1.id, user_id: orga.id).moderator
    end

    test "supprime un message de son salon, pas d'un autre salon, pas de l'équipe", %{
      orga: orga,
      awa: awa,
      admin: admin,
      r1: r1,
      r2: r2
    } do
      dans_r1 = ecrire(awa, r1)
      dans_r2 = ecrire(awa, r2)
      de_l_equipe = ecrire(admin, r1)

      assert {:ok, supprime} = Messaging.delete_message(orga, dans_r1.id)
      assert supprime.deleted_by_id == orga.id
      assert Messaging.delete_message(orga, dans_r2.id) == {:error, :forbidden}
      assert Messaging.delete_message(orga, de_l_equipe.id) == {:error, :forbidden}
      # Un simple membre, rien de plus qu'avant (D020).
      assert Messaging.delete_message(awa, ecrire(orga, r1).id) == {:error, :forbidden}
    end

    test "dans un salon archivé, il supprime encore (D034)", %{
      account: account,
      orga: orga,
      awa: awa,
      r1: r1
    } do
      message = ecrire(awa, r1)

      entrer(account, orga.external_id, [salon("r:1", %{"moderator" => true, "archived" => true})])

      assert {:error, :archived} = Messaging.toggle_handled(orga, message.id)
      assert {:ok, _} = Messaging.delete_message(orga, message.id)
    end

    test "traite, épingle, mais ni chez l'équipe ni ailleurs", %{
      orga: orga,
      awa: awa,
      admin: admin,
      r1: r1,
      r2: r2
    } do
      message = ecrire(awa, r1)
      assert {:ok, %{handled_by_id: id}} = Messaging.toggle_handled(orga, message.id)
      assert id == orga.id
      assert {:error, :forbidden} = Messaging.toggle_handled(orga, ecrire(admin, r1).id)
      assert {:error, :forbidden} = Messaging.toggle_handled(orga, ecrire(awa, r2).id)

      assert {:ok, _} = Messaging.epingler(orga, message.id)
      assert {:ok, _} = Messaging.desepingler(orga, Repo.get!(Room, r1.id))
      assert {:error, :forbidden} = Messaging.epingler(orga, ecrire(awa, r2).id)

      # L'épingle de l'équipe ne se remplace ni ne se retire.
      assert {:ok, _} = Messaging.epingler(admin, message.id)
      assert {:error, :forbidden} = Messaging.epingler(orga, ecrire(awa, r1).id)
      assert {:error, :forbidden} = Messaging.desepingler(orga, Repo.get!(Room, r1.id))
    end

    test "voit l'effectif et tous les membres de son salon ; est vu et nommé comme l'équipe", %{
      orga: orga,
      awa: awa,
      r1: r1,
      r2: r2
    } do
      assert Messaging.headcount_visible?(orga, r1)
      refute Messaging.headcount_visible?(orga, r2)
      refute Messaging.headcount_visible?(awa, r1)

      assert awa.id in Enum.map(Messaging.room_participants(r1, orga), & &1.id)
      refute awa.id in Enum.map(Messaging.room_participants(r2, orga), & &1.id)
      assert orga.id in Enum.map(Messaging.room_participants(r1, awa), & &1.id)
      assert orga.id in Enum.map(Messaging.nommables(r1), & &1.id)
      assert Direct.visible?(orga, awa)
      assert Direct.visible?(awa, orga)
    end

    test "modifie la description de son salon, sauf si l'hôte la tient", %{
      account: account,
      orga: orga,
      awa: awa,
      r1: r1,
      r2: r2
    } do
      assert {:ok, _} = Messaging.update_description(orga, r1, "Du modérateur")
      assert {:error, :forbidden} = Messaging.update_description(orga, r2, "Non")
      assert {:error, :forbidden} = Messaging.update_description(awa, r1, "Non")

      entrer(account, orga.external_id, [
        salon("r:1", %{"moderator" => true, "description" => "H"})
      ])

      assert {:error, :host_description} =
               Messaging.update_description(orga, salon_par_cle(account, "r:1"), "Non")
    end
  end

  describe "le teint des émojis" do
    test "seulement sur les personnes et les mains (Emoji_Modifier_Base)" do
      assert Emojis.with_tone("👍", "medium_dark") == "👍🏾"
      assert Emojis.with_tone("🙏", "dark") == "🙏🏿"
      assert Emojis.with_tone("☝️", "medium") == "☝🏽"
      assert Emojis.with_tone("👍🏾", "medium") == "👍🏽"
      assert Emojis.with_tone("👍🏾", "none") == "👍"
      assert Emojis.with_tone("❤️", "medium_dark") == "❤️"
      assert Emojis.with_tone("🔥", "medium_dark") == "🔥"
      assert Emojis.with_tone("🇫🇷", "dark") == "🇫🇷"
      assert Emojis.with_tone("👍", "none") == "👍"

      assert "👍🏾" in Emojis.quick("medium_dark")
      assert "❤️" in Emojis.quick("medium_dark")
      assert Emojis.quick() == Emojis.quick("none")
    end

    test "une réaction teintée passe, un teint sur un émoji qui n'en prend pas non", %{
      account: account
    } do
      assert Emojis.allowed?("👍🏾")
      assert Emojis.allowed?("💪🏿")
      refute Emojis.allowed?("🔥🏾")
      refute Emojis.allowed?("🦊🏾")

      awa = user_fixture(account)
      message = ecrire(awa, room_of(awa))
      assert {:ok, m} = Messaging.toggle_reaction(awa, message.id, "👍🏾")
      assert [%{emoji: "👍🏾"}] = m.reactions
      assert {:error, :emoji} = Messaging.toggle_reaction(awa, message.id, "🔥🏾")
    end

    test "le teint de l'instance par défaut, celui du membre s'il en a choisi un", %{
      account: account
    } do
      awa = user_fixture(account)
      assert Emojis.tone_for(awa) == "none"
      refute Emojis.tone_choice?()

      Application.put_env(:kora, :default_skin_tone, "medium_dark")
      assert Emojis.tone_for(awa) == "medium_dark"
      assert Emojis.tone_choice?()

      {:ok, awa} = Accounts.update_settings(awa, %{"skin_tone" => "dark"})
      assert Emojis.tone_for(awa) == "dark"
      assert {:error, _} = Accounts.update_settings(awa, %{"skin_tone" => "violet"})

      Application.put_env(:kora, :default_skin_tone, "n'importe quoi")
      assert Emojis.default_tone() == "none"
    end
  end
end
