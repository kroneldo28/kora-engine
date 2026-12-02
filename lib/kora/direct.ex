defmodule Kora.Direct do
  @moduledoc """
  Les messages privés (D030).

  Une conversation privée est un salon de type `direct` à deux membres,
  retrouvé par sa clé. **L'équipe n'y entre pas** : la règle « les
  administrateurs sont dans tous les salons » (D015) s'arrête là, et aucune
  vue d'administration — statistiques, veille, membres — ne les liste.

  Qui écrit à qui :

  - à un membre **visible** : quelqu'un qui a écrit dans un salon que l'on
    partage, ou un membre de l'équipe (D015 : on découvre quelqu'un quand il
    écrit), ou quelqu'un avec qui l'on partage un salon aux membres visibles
    (D036), ou un salon que l'un des deux modère (D037) ;
  - un membre qui **refuse les messages privés** ne reçoit que ceux de
    l'équipe — et du concierge, quand il existera (F23) ;
  - un **blocage** coupe la conversation dans les deux sens, sans prévenir la
    personne bloquée. L'équipe ne se bloque pas : elle doit pouvoir joindre
    chacun.
  """
  import Ecto.Query

  alias Kora.Accounts.User
  alias Kora.Messaging.{Block, Membership, Message, Room}
  alias Kora.Repo

  @type refus ::
          :soi_meme | :inactif | :invisible | :refuse | :vous_refusez | :bloque | :vous_bloquez

  @doc "La clé d'une conversation, la même quel que soit celui qui l'ouvre."
  def cle(%User{id: a}, %User{id: b}) when is_integer(a) and is_integer(b),
    do: "direct:#{Enum.min([a, b])}:#{Enum.max([a, b])}"

  @doc """
  Le lecteur voit-il ce membre (D015) ? Toujours l'équipe, et l'équipe voit
  tout le monde ; sinon, qui a écrit dans un salon partagé — pas dans une
  conversation privée —, ou qui partage avec lui un salon aux membres
  visibles (D036) ou un salon que l'un des deux modère (D037) : le modérateur
  y voit tout le monde, et chacun y voit son modérateur.
  """
  def visible?(%User{} = lecteur, %User{} = membre) do
    cond do
      lecteur.id == membre.id -> true
      User.admin?(membre) or User.admin?(lecteur) -> true
      partagent_un_salon_aux_membres_visibles?(lecteur, membre) -> true
      true -> a_ecrit_dans_un_salon_partage?(lecteur, membre)
    end
  end

  # Les deux y sont membres actifs ; un salon retiré (D034) n'a plus de membres.
  defp partagent_un_salon_aux_membres_visibles?(lecteur, membre) do
    Repo.exists?(
      from r in Room,
        join: a in Membership,
        on: a.room_id == r.id and a.user_id == ^lecteur.id and a.active,
        join: b in Membership,
        on: b.room_id == r.id and b.user_id == ^membre.id and b.active,
        where: r.active and is_nil(r.retired_at) and r.type != "direct",
        where: r.members_visible or a.moderator or b.moderator
    )
  end

  defp a_ecrit_dans_un_salon_partage?(lecteur, membre) do
    Repo.exists?(
      from x in Message,
        join: r in assoc(x, :room),
        join: m in Membership,
        on: m.room_id == r.id and m.user_id == ^lecteur.id and m.active,
        where: x.creator_id == ^membre.id and x.active and r.active and r.type != "direct"
    )
  end

  def bloque?(%User{id: bloqueur}, %User{id: bloque}),
    do:
      Repo.exists?(from b in Block, where: b.blocker_id == ^bloqueur and b.blocked_id == ^bloque)

  @doc "`de` peut-il écrire en privé à `a` ? `:ok` ou la raison du refus."
  def peut_ecrire(%User{} = de, %User{} = a) do
    cond do
      de.id == a.id -> {:error, :soi_meme}
      not (de.active and a.active) or de.account_id != a.account_id -> {:error, :inactif}
      # L'équipe — et demain le concierge — écrit toujours (D030).
      User.admin?(de) -> :ok
      true -> entre_membres(de, a)
    end
  end

  # Un membre écrit : le blocage d'abord, puis l'équipe, toujours joignable,
  # puis les choix de chacun et la visibilité (D015).
  defp entre_membres(de, a) do
    cond do
      bloque?(a, de) -> {:error, :bloque}
      bloque?(de, a) -> {:error, :vous_bloquez}
      User.admin?(a) -> :ok
      true -> choix_des_membres(de, a)
    end
  end

  defp choix_des_membres(de, a) do
    cond do
      not a.accepts_direct_messages -> {:error, :refuse}
      # Qui refuse les messages des membres n'en ouvre pas : on ne lui
      # répondrait pas.
      not de.accepts_direct_messages -> {:error, :vous_refusez}
      not visible?(de, a) -> {:error, :invisible}
      true -> :ok
    end
  end

  @doc "Ouvre — ou retrouve — la conversation de `de` avec `a`."
  def ouvrir(%User{} = de, %User{} = a) do
    with :ok <- peut_ecrire(de, a), do: {:ok, trouver_ou_creer(de, a)}
  end

  @doc """
  La conversation, sans vérifier qui écrit — pour le message de bienvenue
  (D030), qui part de l'équipe.
  """
  def trouver_ou_creer(%User{} = de, %User{} = a) do
    key = cle(de, a)

    {:ok, room} =
      Repo.transaction(fn ->
        room =
          Repo.get_by(Room, account_id: de.account_id, key: key) ||
            Repo.insert!(
              %Room{account_id: de.account_id, type: "direct", key: key, name: "Message privé"},
              on_conflict: {:replace, [:updated_at]},
              conflict_target: {:unsafe_fragment, "(account_id, key) WHERE key IS NOT NULL"},
              returning: true
            )

        now = DateTime.utc_now() |> DateTime.truncate(:second)

        Repo.insert_all(
          Membership,
          for(
            u <- [de, a],
            do: %{room_id: room.id, user_id: u.id, inserted_at: now, updated_at: now}
          ),
          on_conflict: [set: [active: true, updated_at: now]],
          conflict_target: [:room_id, :user_id]
        )

        room
      end)

    room
  end

  @doc "L'autre personne d'une conversation privée, vue par le lecteur."
  def interlocuteur(%Room{type: "direct"} = room, %User{} = lecteur) do
    Repo.one(
      from u in User,
        join: m in Membership,
        on: m.user_id == u.id and m.room_id == ^room.id,
        where: u.id != ^lecteur.id,
        limit: 1
    )
  end

  def interlocuteur(_room, _lecteur), do: nil

  @doc "Les autres personnes de plusieurs conversations, en une requête : `%{room_id => user}`."
  def interlocuteurs([], _lecteur), do: %{}

  def interlocuteurs(room_ids, %User{} = lecteur) do
    from(u in User,
      join: m in Membership,
      on: m.user_id == u.id and m.room_id in ^room_ids,
      where: u.id != ^lecteur.id,
      select: {m.room_id, u}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc "Ne plus recevoir de messages privés de ce membre. L'équipe ne se bloque pas."
  def bloquer(%User{} = lecteur, %User{} = membre) do
    cond do
      lecteur.id == membre.id ->
        {:error, :soi_meme}

      User.admin?(membre) ->
        {:error, :equipe}

      true ->
        Repo.insert!(%Block{blocker_id: lecteur.id, blocked_id: membre.id}, on_conflict: :nothing)
        :ok
    end
  end

  def debloquer(%User{} = lecteur, %User{} = membre) do
    from(b in Block, where: b.blocker_id == ^lecteur.id and b.blocked_id == ^membre.id)
    |> Repo.delete_all()

    :ok
  end
end
