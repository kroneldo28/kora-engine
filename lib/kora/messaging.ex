defmodule Kora.Messaging do
  @moduledoc """
  Rooms, messages and what each member has read.

  Every change is broadcast on the community's topic, so an open page shows a
  message the moment it is written and marks the other rooms as unread.
  """
  import Ecto.Query
  use Gettext, backend: KoraWeb.Gettext

  alias Kora.Accounts.{Account, User}
  alias Kora.Messaging.{Attachment, Emojis, Membership, Mention, Message, Reaction, Room}
  alias Kora.Repo
  alias Kora.Workers.LeavingNotice

  @page_size 50

  @preloads [
    :creator,
    :attachments,
    :handled_by,
    :deleted_by,
    reactions: :user,
    mentions: :user,
    reply_to: [:creator, :attachments]
  ]
  # Se reprendre, oui ; réécrire l'histoire une semaine plus tard, non (D020).
  @delete_window_hours 24

  def topic(%Account{id: id}), do: "account:#{id}"
  def topic(account_id) when is_integer(account_id), do: "account:#{account_id}"

  def subscribe(%Account{} = account), do: Phoenix.PubSub.subscribe(Kora.PubSub, topic(account))

  ## Rooms

  def create_room(%Account{} = account, attrs) do
    Repo.transaction(fn ->
      room = %Room{account_id: account.id} |> Room.changeset(attrs) |> Repo.insert!()
      now = DateTime.truncate(now(), :second)

      rows =
        from(u in User, where: u.account_id == ^account.id and u.active, select: u.id)
        |> Repo.all()
        |> Enum.map(&%{room_id: room.id, user_id: &1, inserted_at: now, updated_at: now})

      Repo.insert_all(Membership, rows, on_conflict: :nothing)
      room
    end)
  end

  @doc "Puts a new member in every open room."
  def join_open_rooms(%User{} = user) do
    now = DateTime.truncate(now(), :second)

    rows =
      from(r in Room,
        where: r.account_id == ^user.account_id and r.active and r.type == "open",
        select: r.id
      )
      |> Repo.all()
      |> Enum.map(&%{room_id: &1, user_id: user.id, inserted_at: now, updated_at: now})

    Repo.insert_all(Membership, rows, on_conflict: :nothing)
    :ok
  end

  @doc """
  Places a member in the rooms the host application computed for them (D010).

  A managed room exists once per `key` and is created on first need; its name
  and position follow the application. The member leaves a managed room that
  is no longer in the list — a property sold, a move abroad — but never an
  open room.

  A room sent with `"archived" => true` stays in the member's list, read-only
  (D034): `archived_at` is set by the first pass that says so and kept by the
  next ones; a pass that sends the room without it takes the archive back. A
  retired room is ignored: no pass reopens or recreates it.

  `"members_visible" => true` (D036) shows the room's members to one another
  from their first visit; absent or `false`, someone is seen when they write
  (D015). Taken from every pass, like the name, archived or not.

  `"description"` (D037), when the key is there — even `null` —, makes the
  description the host's: replaced at every pass, cut to 200 characters, no
  longer editable in Kora. `"descriptions"` (`%{"en" => "..."}`) translates
  it, as `"names"` translates the name. Without the key, the team writes it
  (D016).

  `"moderator" => true` (D037) makes this member a moderator of this room;
  every pass sets it again, absent means `false`, and leaving the room's list
  ends it at once.
  """
  def sync_managed_rooms(%User{} = user, rooms) when is_list(rooms) do
    now = DateTime.truncate(now(), :second)

    entries =
      rooms
      |> Enum.map(&upsert_managed_room(user.account_id, &1, now))
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq_by(&elem(&1, 0))

    room_ids = Enum.map(entries, &elem(&1, 0))

    if User.admin?(user) do
      join_every_room(user, now)
    end

    join_own_rooms(user, entries, now)

    # Modérateur d'un salon tant que l'hôte le dit (D037) : un salon qui n'est
    # plus dans la liste, ou cité sans `moderator`, ne l'est plus.
    from(m in Membership,
      where: m.user_id == ^user.id and m.moderator and m.room_id not in ^room_ids
    )
    |> Repo.update_all(set: [moderator: false, updated_at: now])

    # A room with an owner again wakes up.
    from(r in Room, where: r.id in ^room_ids and not is_nil(r.idle_since))
    |> Repo.update_all(set: [idle_since: nil])

    if User.admin?(user) do
      # An administrator stays in every room; only what their own account says
      # still counts as being an owner of it.
      from(m in Membership,
        where: m.user_id == ^user.id and m.from_data and m.room_id not in ^room_ids
      )
      |> Repo.update_all(set: [from_data: false, updated_at: now])
    else
      start_leaving(user, room_ids, now)
    end

    :ok
  end

  # The rooms that the person's own account puts them in (D019), and whether
  # they moderate each of them (D037).
  defp join_own_rooms(user, entries, now) do
    Repo.insert_all(
      Membership,
      Enum.map(entries, fn {room_id, moderator} ->
        %{
          room_id: room_id,
          user_id: user.id,
          from_data: true,
          moderator: moderator,
          active: true,
          leaving_at: nil,
          inserted_at: now,
          updated_at: now
        }
      end),
      on_conflict: {:replace, [:active, :leaving_at, :from_data, :moderator, :updated_at]},
      conflict_target: [:room_id, :user_id]
    )
  end

  defp upsert_managed_room(account_id, attrs, now) do
    key = attrs["key"]

    archived = attrs["archived"] == true

    fields =
      [
        name: String.slice(attrs["name"], 0, 60),
        position: attrs["position"] || 100,
        # Repris à chaque laissez-passer, comme le nom (D036) : absent, faux.
        members_visible: attrs["members_visible"] == true
      ] ++ description_fields(attrs)

    {created, _} =
      Repo.insert_all(
        Room,
        [
          %{
            account_id: account_id,
            key: key,
            type: "managed",
            archived_at: if(archived, do: now),
            inserted_at: now,
            updated_at: now
          }
          |> Map.merge(Map.new(fields))
        ],
        on_conflict: :nothing,
        conflict_target: {:unsafe_fragment, "(account_id, key) WHERE key IS NOT NULL"}
      )

    room =
      Repo.one!(from r in Room, where: r.account_id == ^account_id and r.key == ^key)

    if room.retired_at,
      do: nil,
      else:
        {update_managed_room(room, fields, archived, created, now), attrs["moderator"] == true}
  end

  # La description appartient à l'hôte dès qu'il envoie la clé, même vide
  # (D037) : le dernier laissez-passer décide, l'équipe ne la réécrit plus.
  # Sans la clé, celle de l'équipe reste (D016).
  defp description_fields(%{"description" => description} = attrs) do
    [
      description: host_description(description),
      description_by_host: true,
      translations:
        Map.merge(translations(attrs["names"]), descriptions(attrs["descriptions"]), fn
          _locale, nom, desc -> Map.merge(nom, desc)
        end)
    ]
  end

  defp description_fields(attrs),
    do: [description_by_host: false, translations: translations(attrs["names"])]

  @description_max 200

  @doc """
  Une description venue de l'hôte (D037), en texte brut : espaces et lignes
  vides resserrés, caractères de contrôle retirés, coupée proprement à
  #{@description_max} caractères — à la fin d'un mot, avec « … » — plutôt que
  refusée. Vide : pas de description. Jamais lue comme du HTML : l'affichage
  l'échappe.
  """
  def host_description(text) when is_binary(text) do
    text =
      text
      |> String.replace(~r/\r\n?/, "\n")
      |> String.replace(~r/[ \t]+/u, " ")
      |> String.replace(~r/[^\P{Cc}\n]/u, "")
      |> String.replace(~r/ *\n */, "\n")
      |> String.replace(~r/\n{3,}/, "\n\n")
      |> String.trim()

    cond do
      text == "" -> nil
      String.length(text) <= @description_max -> text
      true -> couper(text)
    end
  end

  def host_description(_), do: nil

  defp couper(text) do
    debut = String.slice(text, 0, @description_max - 1)

    debut =
      case Regex.run(~r/^(.*)\s\S*$/su, debut) do
        [_, avant] when byte_size(avant) > 0 ->
          if String.length(avant) >= div(@description_max * 2, 3), do: avant, else: debut

        _ ->
          debut
      end

    String.trim_trailing(debut) <> "…"
  end

  # %{"en" => "..."} de l'hôte devient %{"en" => %{"description" => "..."}}.
  defp descriptions(map) when is_map(map) do
    map
    |> Enum.filter(fn {locale, _} -> is_binary(locale) end)
    |> Enum.map(fn {locale, text} -> {String.slice(locale, 0, 5), host_description(text)} end)
    |> Enum.reject(fn {_, description} -> is_nil(description) end)
    |> Map.new(fn {locale, description} -> {locale, %{"description" => description}} end)
  end

  defp descriptions(_), do: %{}

  # Un salon retiré (D034) ne se rouvre plus : `upsert_managed_room/3` l'écarte avant.
  defp update_managed_room(room, fields, archived, created, now) do
    # La date du premier laissez-passer qui l'archive reste : c'est d'elle que
    # court le délai de lecture (D034), pas du dernier passage d'un membre.
    archived_at = if archived, do: room.archived_at || now

    room
    |> Ecto.Changeset.change(fields ++ [active: true, archived_at: archived_at])
    |> Repo.update!()

    # Administrators are in every room, from its first day (D015).
    if created == 1, do: join_admins(room, now)
    room.id
  end

  defp join_admins(room, now) do
    rows =
      from(u in User,
        where: u.account_id == ^room.account_id and u.active and u.role == "administrator",
        select: u.id
      )
      |> Repo.all()
      |> Enum.map(&%{room_id: room.id, user_id: &1, inserted_at: now, updated_at: now})

    Repo.insert_all(Membership, rows, on_conflict: :nothing)
  end

  defp join_every_room(user, now) do
    # Pas les conversations privées : l'équipe n'y entre pas (D030).
    rows =
      from(r in Room,
        where: r.account_id == ^user.account_id and r.active and r.type != "direct",
        select: r.id
      )
      |> Repo.all()
      |> Enum.map(&%{room_id: &1, user_id: user.id, inserted_at: now, updated_at: now})

    Repo.insert_all(Membership, rows,
      on_conflict: [set: [active: true, leaving_at: nil, updated_at: now]],
      conflict_target: [:room_id, :user_id]
    )
  end

  # The member no longer qualifies for these rooms (a property sold, a move):
  # they keep them for a month, and are told by e-mail (D015). An instance may
  # set the delay to 0 (D031, Kwemou): the member leaves at once, without e-mail.
  defp start_leaving(user, room_ids, now) do
    case Application.get_env(:kora, :leaving_grace_days, 30) do
      days when is_integer(days) and days > 0 -> start_leaving(user, room_ids, now, days)
      _ -> leave_now(user, room_ids, now)
    end
  end

  defp leave_now(user, room_ids, now) do
    from(m in Membership,
      join: r in assoc(m, :room),
      where: m.user_id == ^user.id and m.active,
      where: r.type == "managed" and r.id not in ^room_ids
    )
    |> Repo.update_all(set: [active: false, leaving_at: nil, updated_at: now])
  end

  defp start_leaving(user, room_ids, now, days) do
    leaving_at = DateTime.add(now, days, :day)

    {_, leaving} =
      from(m in Membership,
        join: r in assoc(m, :room),
        where: m.user_id == ^user.id and m.active and is_nil(m.leaving_at),
        where: r.type == "managed" and r.id not in ^room_ids,
        select: m.id
      )
      |> Repo.update_all(set: [leaving_at: leaving_at, updated_at: now])

    if leaving != [] do
      Oban.insert!(LeavingNotice.new(%{user_id: user.id, membership_ids: leaving}))
    end
  end

  @doc """
  The daily housekeeping (D015): members whose month of grace is over leave
  their rooms; a managed room without any owner goes idle — hidden from
  members, still listed for administrators.
  """
  def housekeeping(now \\ DateTime.utc_now()) do
    from(m in Membership, where: m.active and not is_nil(m.leaving_at) and m.leaving_at <= ^now)
    |> Repo.update_all(set: [active: false, leaving_at: nil, updated_at: now])

    # Un propriétaire du salon : quelqu'un que ses propres données y placent —
    # administrateur compris, s'il a un bien dans ce Land (D019).
    owners =
      from m in Membership,
        join: u in assoc(m, :user),
        where: m.active and m.from_data and u.active,
        select: m.room_id

    from(r in Room,
      where: r.type == "managed" and is_nil(r.retired_at) and is_nil(r.idle_since),
      where: r.id not in subquery(owners)
    )
    |> Repo.update_all(set: [idle_since: now])

    from(r in Room, where: not is_nil(r.idle_since) and r.id in subquery(owners))
    |> Repo.update_all(set: [idle_since: nil])

    retire_archived_rooms(now)
  end

  @doc """
  Retires the rooms archived for longer than `:archive_readable_days` (D034):
  every membership ends — administrators' too —, the room is marked
  `retired_at` and deactivated, so that no page, no API of the host and no
  pass reaches or reopens it. Nothing is deleted: messages, attachments and
  files stay in the database and on disk, for the operators only. Without the
  setting — Patrimoware — an archived room stays readable for ever.
  """
  def retire_archived_rooms(now \\ DateTime.utc_now()) do
    case Application.get_env(:kora, :archive_readable_days) do
      days when is_integer(days) and days >= 0 ->
        now = DateTime.truncate(now, :second)
        cutoff = DateTime.add(now, -days, :day)

        from(r in Room,
          where: not is_nil(r.archived_at) and r.archived_at <= ^cutoff and is_nil(r.retired_at),
          select: r.id
        )
        |> Repo.all()
        |> Enum.each(&retire_room(&1, now))

      _ ->
        :ok
    end
  end

  defp retire_room(room_id, now) do
    Repo.transaction(fn ->
      from(m in Membership, where: m.room_id == ^room_id)
      |> Repo.update_all(set: [active: false, leaving_at: nil, updated_at: now])

      from(r in Room, where: r.id == ^room_id)
      |> Repo.update_all(set: [retired_at: now, active: false, idle_since: nil, updated_at: now])
    end)
  end

  def leaving_memberships(ids) do
    from(m in Membership,
      where: m.id in ^ids and m.active and not is_nil(m.leaving_at),
      preload: :room
    )
    |> Repo.all()
  end

  # %{"de" => "Bayern"} from the host becomes %{"de" => %{"name" => "Bayern"}}.
  defp translations(names) when is_map(names) do
    for {locale, name} <- names, is_binary(locale) and is_binary(name), into: %{} do
      {String.slice(locale, 0, 5), %{"name" => String.slice(name, 0, 60)}}
    end
  end

  defp translations(_), do: %{}

  @doc "Les salons d'un membre, du plus actif au plus calme, avec ce qui y est nouveau."
  def list_rooms(%User{} = user), do: member_rooms(user, false)

  @doc """
  Les salons archivés d'un membre (D034, D035) : ils ne sont plus dans la liste
  des salons — on n'y écrit plus — et se relisent depuis « en veille ».
  """
  def archived_rooms(%User{} = user), do: member_rooms(user, true)

  defp member_rooms(%User{} = user, archived) do
    from(r in Room,
      join: m in Membership,
      on: m.room_id == r.id and m.user_id == ^user.id and m.active,
      where: r.account_id == ^user.account_id and r.active,
      where: is_nil(r.idle_since),
      where: is_nil(r.archived_at) != ^archived,
      # Par activité (D023) : le salon où l'on vient d'écrire passe en tête.
      # `position` ne sert plus que d'ordre de repli, pour les salons muets.
      order_by: [desc_nulls_last: r.last_active_at, asc: r.position, asc: r.id],
      select: %{
        r
        | unread_count:
            fragment(
              "(select count(*) from messages x where x.room_id = ? and x.active and x.creator_id <> ? and x.inserted_at > coalesce(?, '-infinity'))",
              r.id,
              ^user.id,
              m.last_read_at
            ),
          mention_count:
            fragment(
              "(select count(*) from messages x join mentions n on n.message_id = x.id and n.user_id = ? where x.room_id = ? and x.active and x.inserted_at > coalesce(?, '-infinity'))",
              ^user.id,
              r.id,
              m.last_read_at
            )
      }
    )
    |> Repo.all()
    |> Enum.map(&%{Room.localize(&1, user.locale) | unread: &1.unread_count > 0})
    |> avec_interlocuteurs(user)
  end

  # Une conversation privée se nomme par l'autre personne (D030).
  defp avec_interlocuteurs(rooms, user) do
    autres =
      rooms
      |> Enum.filter(&Room.direct?/1)
      |> Enum.map(& &1.id)
      |> Kora.Direct.interlocuteurs(user)

    Enum.map(rooms, fn r ->
      case autres[r.id] do
        nil -> r
        autre -> %{r | interlocuteur: autre, name: autre.name}
      end
    end)
  end

  # Un salon où quelqu'un écrit n'est pas endormi (D022) : il ressort de la
  # veille, sinon ses messages ne compteraient nulle part — ni dans la liste
  # des salons, ni dans le point vert de Patrimoware.
  defp reveiller(%Room{idle_since: nil}), do: :ok

  defp reveiller(%Room{} = room) do
    from(r in Room, where: r.id == ^room.id) |> Repo.update_all(set: [idle_since: nil])
    :ok
  end

  @doc """
  Les salons en veille d'une communauté, pour les administrateurs (D020).

  Ils ne sont plus dans la liste des salons : elle reste courte, et la veille
  se consulte quand on la cherche.
  """
  def idle_rooms(%Account{id: account_id}) do
    from(r in Room,
      where: r.account_id == ^account_id and r.active and not is_nil(r.idle_since),
      order_by: [desc_nulls_last: r.last_active_at, asc: r.position, asc: r.id]
    )
    |> Repo.all()
  end

  @doc """
  How many of the member's rooms have something new for them (D017). An
  archived room never counts (D034): nothing can be answered there.
  """
  def unread_rooms(%User{} = user),
    do: user |> list_rooms() |> Enum.count(& &1.unread)

  @doc """
  Is the room archived (D034)? Read from the database, not from the struct a
  page holds: a page opened before the archive must not write in it either.
  """
  def room_archived?(room_id) when is_integer(room_id),
    do: Repo.exists?(from r in Room, where: r.id == ^room_id and not is_nil(r.archived_at))

  # Toute écriture passe par ici : un salon archivé se relit, rien de plus (D034).
  defp writable(room_id), do: if(room_archived?(room_id), do: {:error, :archived}, else: :ok)

  @doc "A managed room of the member, found by the key the host application gave it (D031)."
  def get_room_by_key(%User{} = user, key) when is_binary(key) do
    from(r in Room,
      join: m in Membership,
      on: m.room_id == r.id and m.user_id == ^user.id and m.active,
      where: r.key == ^key and r.account_id == ^user.account_id and r.active,
      select: r.id
    )
    |> Repo.one()
  end

  def get_room(%User{} = user, id) do
    from(r in Room,
      join: m in Membership,
      on: m.room_id == r.id and m.user_id == ^user.id and m.active,
      where: r.id == ^id and r.account_id == ^user.account_id and r.active
    )
    |> Repo.one()
    |> then(&(&1 && Room.localize(&1, user.locale)))
    |> then(&(&1 && hd(avec_interlocuteurs([&1], user))))
  end

  def mark_read(%User{} = user, %Room{} = room) do
    from(m in Membership, where: m.room_id == ^room.id and m.user_id == ^user.id)
    |> Repo.update_all(set: [last_read_at: now()])

    :ok
  end

  ## Messages

  @doc "The last page of a room, oldest first; `before` pages further back."
  def list_messages(%Room{} = room, opts \\ []) do
    limit = Keyword.get(opts, :limit, @page_size)

    query =
      from m in Message,
        where: m.room_id == ^room.id,
        # Une suppression par un administrateur laisse une ligne à sa place ;
        # celle de l'auteur ne laisse rien (D020).
        where: m.active or (not is_nil(m.deleted_by_id) and m.deleted_by_id != m.creator_id),
        order_by: [desc: m.id],
        limit: ^limit,
        preload: ^@preloads

    query =
      case Keyword.get(opts, :before) do
        nil -> query
        before_id -> where(query, [m], m.id < ^before_id)
      end

    query |> Repo.all() |> Enum.reverse()
  end

  def page_size, do: @page_size

  def get_message(id) do
    Message
    |> where(id: ^id, active: true)
    |> preload([:creator, :attachments, :room])
    |> Repo.one()
  end

  @doc """
  Posts a message with the attachments already stored by `Kora.Uploads`.

  `client_message_id` makes a double send harmless: the unique index refuses
  the second one, and `duplicate?/1` lets the caller ignore it.
  """
  def create_message(user, room, attrs, attachments \\ [])

  def create_message(%User{} = user, %Room{} = room, attrs, attachments) do
    with :ok <- writable(room.id), do: write_message(user, room, attrs, attachments)
  end

  # « Annonces »: only administrators post there (D015).
  defp write_message(%User{role: role}, %Room{admins_only: true}, _attrs, _attachments)
       when role != "administrator",
       do: {:error, :admins_only}

  # Un message privé ne part que si l'écriture reste permise : un blocage ou un
  # refus posé depuis s'applique aussi à la conversation déjà ouverte (D030).
  defp write_message(%User{} = user, %Room{type: "direct"} = room, attrs, attachments) do
    case Kora.Direct.interlocuteur(room, user) do
      nil ->
        {:error, :direct_refuse}

      autre ->
        case Kora.Direct.peut_ecrire(user, autre) do
          :ok -> insert_message(user, room, attrs, attachments)
          {:error, raison} -> {:error, {:direct_refuse, raison}}
        end
    end
  end

  defp write_message(%User{} = user, %Room{} = room, attrs, attachments),
    do: insert_message(user, room, attrs, attachments)

  defp insert_message(%User{} = user, %Room{} = room, attrs, attachments) do
    attrs = Map.update(attrs, "reply_to_id", nil, &valid_reply_target(room, &1))

    changeset =
      %Message{room_id: room.id, creator_id: user.id}
      |> Message.changeset(attrs, length(attachments))

    result =
      Repo.transaction(fn ->
        case Repo.insert(changeset) do
          {:ok, message} -> record_message(message, user, room, attachments)
          {:error, changeset} -> Repo.rollback(changeset)
        end
      end)

    with {:ok, message} <- result do
      reveiller(room)
      diffuser(room, {:message_created, message})
      {:ok, message}
    end
  end

  defp record_message(message, user, room, attachments) do
    Enum.each(attachments, fn a ->
      Repo.insert!(%Attachment{
        message_id: message.id,
        storage_key: a.storage_key,
        filename: a.filename,
        content_type: a.content_type,
        byte_size: a.byte_size
      })
    end)

    from(r in Room, where: r.id == ^room.id)
    |> Repo.update_all(inc: [messages_count: 1], set: [last_active_at: message.inserted_at])

    from(m in Membership, where: m.room_id == ^room.id and m.user_id == ^user.id)
    |> Repo.update_all(set: [last_read_at: message.inserted_at])

    enregistrer_mentions(message, room)
    Repo.preload(message, @preloads)
  end

  # A reply points to an active message of the same room, or to nothing.
  defp valid_reply_target(room, id) do
    with id when is_binary(id) or is_integer(id) <- id,
         {id, ""} <- Integer.parse(to_string(id)),
         true <-
           Repo.exists?(
             from m in Message, where: m.id == ^id and m.room_id == ^room.id and m.active
           ) do
      id
    else
      _ -> nil
    end
  end

  @doc "The last moment the member read a room, before this visit marks it read."
  def last_read_at(%User{} = user, %Room{} = room) do
    Repo.one(
      from m in Membership,
        where: m.room_id == ^room.id and m.user_id == ^user.id,
        select: m.last_read_at
    )
  end

  @doc "A message as a member of its room sees it, with everything the display needs."
  def get_visible_message(%User{} = user, id) do
    from(m in Message,
      join: mb in Membership,
      on: mb.room_id == m.room_id and mb.user_id == ^user.id and mb.active,
      where: m.id == ^id and m.active,
      preload: ^@preloads
    )
    |> Repo.one()
  end

  @doc "Puts the member's emoji on a message, changes it, or takes it back (D012, D014)."
  def toggle_reaction(%User{} = user, message_id, emoji) do
    with true <- Emojis.allowed?(emoji) || {:error, :emoji},
         %Message{} = message <- get_visible_message(user, message_id) || {:error, :not_found},
         :ok <- writable(message.room_id) do
      # One reaction per member (D014): the same emoji takes it back, another
      # one replaces it.
      case Repo.get_by(Reaction, message_id: message.id, user_id: user.id) do
        nil -> Repo.insert!(%Reaction{message_id: message.id, user_id: user.id, emoji: emoji})
        %Reaction{emoji: ^emoji} = mine -> Repo.delete!(mine)
        mine -> mine |> Ecto.Changeset.change(emoji: emoji) |> Repo.update!()
      end

      refreshed(user, message.id)
    end
  end

  @doc "The author corrects their message. The room sees « modifié »."
  def edit_message(%User{} = user, message_id, body) do
    with %Message{} = message <- get_visible_message(user, message_id) || {:error, :not_found},
         true <- message.creator_id == user.id || {:error, :forbidden},
         :ok <- writable(message.room_id),
         {:ok, edited} <- message |> Message.edit_changeset(%{"body" => body}) |> Repo.update() do
      edited = Repo.preload(edited, :room)
      enregistrer_mentions(edited, edited.room)
      refreshed(user, message.id)
    end
  end

  @doc """
  An administrator — or a moderator of the room (D037), except on a message of
  the team — marks a message as handled, or takes the mark back.
  """
  def toggle_handled(%User{} = user, message_id) do
    with %Message{} = message <- get_visible_message(user, message_id) || {:error, :forbidden},
         true <- may_moderate?(user, message) || {:error, :forbidden},
         :ok <- writable(message.room_id) do
      changes =
        if message.handled_at,
          do: [handled_at: nil, handled_by_id: nil],
          else: [handled_at: DateTime.utc_now(), handled_by_id: user.id]

      message |> Ecto.Changeset.change(changes) |> Repo.update!()
      refreshed(user, message.id)
    end
  end

  defp refreshed(user, message_id) do
    message = get_visible_message(user, message_id)
    diffuser(Repo.get!(Room, message.room_id), {:message_updated, message})
    {:ok, message}
  end

  def duplicate?(%Ecto.Changeset{errors: errors}),
    do: Keyword.has_key?(errors, :client_message_id)

  def duplicate?(_), do: false

  def change_message(attrs \\ %{}), do: Message.changeset(%Message{}, attrs, 1)

  @doc """
  Qui peut supprimer un message (D020) : un administrateur toujours, l'auteur
  pendant #{@delete_window_hours} heures. Passé ce délai, un message fait
  partie de la conversation des autres.
  """
  def can_delete?(user, message, now \\ DateTime.utc_now())

  def can_delete?(%User{} = user, %Message{} = message, now) do
    cond do
      not message.active -> false
      User.admin?(user) -> true
      message.creator_id != user.id -> false
      true -> DateTime.diff(now, message.inserted_at, :hour) < @delete_window_hours
    end
  end

  ## Modérateurs (D037)

  @doc """
  Le membre modère-t-il ce salon (D037) ? L'hôte l'a dit dans le laissez-passer
  (`moderator`), pour ce salon seulement. Lu dans la base à chaque action : une
  page ouverte avant que l'hôte retire le rôle ne modère plus. Jamais dans une
  conversation privée. L'équipe, elle, modère partout sans ce drapeau.
  """
  def moderator?(%User{id: user_id}, room_id) when is_integer(room_id) do
    Repo.exists?(
      from m in Membership,
        join: r in assoc(m, :room),
        where: m.user_id == ^user_id and m.room_id == ^room_id and m.active and m.moderator,
        where: r.active and r.type != "direct"
    )
  end

  def moderator?(_user, _room_id), do: false

  @doc "Les modérateurs actifs d'un salon (D037), pour leur badge."
  def moderator_ids(%Room{type: "direct"}), do: MapSet.new()

  def moderator_ids(%Room{} = room) do
    from(m in Membership,
      join: u in assoc(m, :user),
      where: m.room_id == ^room.id and m.active and m.moderator and u.active,
      select: m.user_id
    )
    |> Repo.all()
    |> MapSet.new()
  end

  @doc """
  Ce lecteur peut-il modérer ce message ? `moderator_here` dit s'il modère le
  salon du message (`moderator?/2`, déjà lu par l'appelant). L'équipe toujours ;
  un modérateur, sauf un message de l'équipe (D037). Le message doit avoir son
  auteur chargé.
  """
  def can_moderate?(%User{} = user, %Message{} = message, moderator_here) do
    cond do
      not message.active -> false
      User.admin?(user) -> true
      moderator_here != true -> false
      true -> not User.admin?(message.creator)
    end
  end

  defp may_moderate?(user, %Message{} = message),
    do: can_moderate?(user, message, User.admin?(user) or moderator?(user, message.room_id))

  @doc "Soft delete (D007). The author, an administrator, or a moderator of the room (D037)."
  def delete_message(%User{} = user, message_id) do
    case deletable_message(user, message_id) do
      nil -> {:error, :not_found}
      message -> delete_if_allowed(user, message)
    end
  end

  # Un message privé ne se supprime que de l'intérieur de sa conversation :
  # l'équipe n'y a pas accès (D030).
  defp deletable_message(user, message_id) do
    from(m in Message,
      join: r in assoc(m, :room),
      left_join: mb in Membership,
      on: mb.room_id == r.id and mb.user_id == ^user.id and mb.active,
      where: m.id == ^message_id and m.active and r.account_id == ^user.account_id,
      # Un salon retiré (D034) est inactif : plus à portée de personne, équipe comprise.
      where: r.active,
      where: r.type != "direct" or not is_nil(mb.id),
      preload: [:creator]
    )
    |> Repo.one()
  end

  defp delete_if_allowed(user, message) do
    cond do
      # La modération reste possible dans un salon archivé (D034) : l'équipe,
      # ou un modérateur du salon (D037), retire un contenu signalé.
      may_moderate?(user, message) ->
        soft_delete(user, message)

      # L'auteur, dans la journée, et pas dans un salon archivé.
      can_delete?(user, message) ->
        with :ok <- writable(message.room_id), do: soft_delete(user, message)

      true ->
        {:error, :forbidden}
    end
  end

  defp soft_delete(user, message) do
    message =
      message
      |> Ecto.Changeset.change(
        active: false,
        deleted_at: DateTime.utc_now(),
        deleted_by_id: user.id
      )
      |> Repo.update!()
      |> Repo.preload(@preloads)

    from(r in Room, where: r.id == ^message.room_id)
    |> Repo.update_all(inc: [messages_count: -1])

    diffuser(Repo.get!(Room, message.room_id), {:message_deleted, message})
    {:ok, message}
  end

  ## Attachments

  @doc "An attachment, only if the member can read its room."
  def get_attachment(%User{} = user, id) do
    from(a in Attachment,
      join: m in assoc(a, :message),
      join: mb in Membership,
      on: mb.room_id == m.room_id and mb.user_id == ^user.id and mb.active,
      where: a.id == ^id and m.active
    )
    |> Repo.one()
  end

  ## Le message épinglé (D030)

  @doc """
  Un administrateur épingle un message de ce salon : le précédent, s'il y en
  avait un, cède sa place. Pas dans une conversation privée — l'équipe n'y est
  pas.
  """
  def epingler(%User{} = user, message_id) do
    with %Message{} = message <- get_visible_message(user, message_id) || {:error, :forbidden},
         %Room{} = room <- Repo.get(Room, message.room_id),
         true <- not Room.direct?(room) || {:error, :direct},
         true <- may_pin?(user, room) || {:error, :forbidden},
         :ok <- writable(room.id) do
      room
      |> Ecto.Changeset.change(
        pinned_message_id: message.id,
        pinned_by_id: user.id,
        pinned_at: DateTime.utc_now()
      )
      |> Repo.update!()
      |> tap(&broadcast(&1.account_id, {:room_pinned, &1.id}))
      |> then(&{:ok, &1})
    end
  end

  @doc "Un administrateur, ou un modérateur du salon (D037), retire l'épingle du salon."
  def desepingler(%User{} = user, %Room{} = room) do
    room = Repo.get(Room, room.id) || room

    cond do
      room.account_id != user.account_id or not may_pin?(user, room) ->
        {:error, :forbidden}

      room_archived?(room.id) ->
        {:error, :archived}

      true ->
        room
        |> Ecto.Changeset.change(pinned_message_id: nil, pinned_by_id: nil, pinned_at: nil)
        |> Repo.update!()
        |> tap(&broadcast(&1.account_id, {:room_pinned, &1.id}))
        |> then(&{:ok, &1})
    end
  end

  @doc """
  Ce lecteur peut-il poser ou retirer l'épingle de ce salon ? L'équipe ; un
  modérateur du salon (D037), sauf si l'épingle en place est celle de
  l'équipe : il ne la remplace ni ne la retire.
  """
  def may_pin?(%User{} = user, %Room{} = room) do
    cond do
      Room.direct?(room) -> false
      User.admin?(user) -> true
      not moderator?(user, room.id) -> false
      true -> not pinned_by_team?(room)
    end
  end

  defp pinned_by_team?(%Room{pinned_message_id: nil}), do: false

  defp pinned_by_team?(%Room{pinned_by_id: id}) when is_integer(id),
    do: Repo.exists?(from u in User, where: u.id == ^id and u.role == "administrator")

  defp pinned_by_team?(_room), do: false

  @doc "Le message épinglé d'un salon, s'il est toujours là — un message supprimé ne s'affiche plus."
  def message_epingle(%Room{pinned_message_id: nil}), do: nil

  def message_epingle(%Room{pinned_message_id: id}) do
    from(m in Message, where: m.id == ^id and m.active, preload: ^@preloads) |> Repo.one()
  end

  @doc """
  An administrator — or a moderator of the room (D037) — rewrites a room's
  description (D016). Refused when the host sends it (D037,
  `{:error, :host_description}`): read from the database, so a page opened
  before the host took it over does not write it either.
  """
  def update_description(%User{} = user, %Room{} = room, description) do
    cond do
      not (User.admin?(user) or moderator?(user, room.id)) ->
        {:error, :forbidden}

      Repo.exists?(from r in Room, where: r.id == ^room.id and r.description_by_host) ->
        {:error, :host_description}

      true ->
        room
        |> Room.changeset(%{description: String.trim(description || "")})
        |> Repo.update()
    end
  end

  ## Mentions (D027)

  @doc """
  Les membres du salon qu'un texte nomme par « @Nom ».

  Le nom affiché du membre, tel qu'il apparaît au club (« Ronel K. »), suivi
  d'autre chose qu'une lettre ou un chiffre : « @Ana » ne nomme pas « Anabelle ».
  Les noms les plus longs passent d'abord, pour qu'« @Ana Maria » ne nomme pas
  aussi « Ana ». L'auteur ne se mentionne pas lui-même.

  Son nom court aussi (D042, « @Awa » pour « Awa · Famille Diallo »),
  s'il ne désigne que lui dans le salon (`noms_de_mention/1`) : avec deux
  Awa, « @Awa » ne nomme personne, et la liste du « @ » insère le nom
  complet.

  Seuls les membres **visibles** dans le salon se nomment : ceux qui y ont
  écrit (D015), ou tous ses membres actifs si l'hôte l'a voulu (D036). Un
  membre silencieux n'apparaît nulle part — ni dans la liste de la zone de
  saisie, ni par un surlignage qui confirmerait sa présence.
  """
  def mentionnes(body, %Room{} = room, auteur_id) when is_binary(body) do
    if String.contains?(body, "@") do
      membres = nommables(room)
      noms = membres |> avec_auteur(auteur_id) |> noms_de_mention()

      membres
      |> Enum.reject(&(&1.id == auteur_id))
      |> Enum.flat_map(fn membre ->
        Enum.uniq([{membre, membre.name}, {membre, noms[membre.id]}])
      end)
      |> Enum.sort_by(fn {_membre, nom} -> String.length(nom) end, :desc)
      |> Enum.reduce({body, []}, &retenir_si_nomme/2)
      |> elem(1)
      |> Enum.uniq_by(& &1.id)
    else
      []
    end
  end

  def mentionnes(_body, _room, _auteur_id), do: []

  # L'auteur compte pour savoir si un nom court est seul dans le salon, même
  # s'il n'y est pas encore visible : la liste du « @ » l'a compté aussi.
  defp avec_auteur(membres, auteur_id) do
    if is_nil(auteur_id) or Enum.any?(membres, &(&1.id == auteur_id)),
      do: membres,
      else: membres ++ List.wrap(Repo.get(User, auteur_id))
  end

  # Un nom trouvé est retiré du texte : « @Ana Maria » ne nomme pas aussi « Ana ».
  defp retenir_si_nomme({membre, nom}, {reste, trouves}) do
    motif = ~r/(?<![\p{L}\p{N}])@#{Regex.escape(nom)}(?![\p{L}\p{N}])/u

    if Regex.match?(motif, reste),
      do: {Regex.replace(motif, reste, ""), [membre | trouves]},
      else: {reste, trouves}
  end

  @doc """
  Le texte qui nomme chacun de ces membres (D042), `%{id => texte}` : son nom
  court s'il en a un et que personne d'autre parmi eux ne le porte — ni comme
  nom court, ni comme nom complet, sans tenir compte des majuscules —,
  sinon son nom complet. C'est ce que la liste du « @ » insère, et ce que
  `mentionnes/3` reconnaît en plus du nom complet.
  """
  def noms_de_mention(membres) do
    porteurs =
      membres
      |> Enum.flat_map(fn m ->
        [m.name, m.short_name] |> Enum.reject(&is_nil/1) |> Enum.map(&{String.downcase(&1), m.id})
      end)
      |> Enum.uniq()
      |> Enum.frequencies_by(&elem(&1, 0))

    Map.new(membres, fn m ->
      seul? = is_binary(m.short_name) and porteurs[String.downcase(m.short_name)] == 1
      {m.id, if(seul?, do: m.short_name, else: m.name)}
    end)
  end

  @doc """
  Ceux qu'on peut nommer dans un salon (D027) : ses membres actifs qui y ont
  déjà écrit — les seuls qu'un lecteur y voit (D015) —, et toujours l'équipe
  du salon (D030). Dans un salon aux membres visibles (D036), tous ses
  membres actifs.
  """
  def nommables(%Room{} = room) do
    from(u in User,
      as: :u,
      join: m in Membership,
      on: m.user_id == u.id and m.room_id == ^room.id and m.active,
      where: u.active,
      # L'équipe se nomme dès le premier message du salon, qu'elle y ait écrit
      # ou non (D030) ; dans une conversation privée, chacun voit l'autre.
      # Dans un salon aux membres visibles (D036), chacun dès son entrée.
      # Les modérateurs du salon aussi, comme l'équipe (D037).
      where:
        u.role == "administrator" or m.moderator or ^Room.direct?(room) or
          ^Room.members_visible?(room) or
          exists(
            from x in Message,
              where: x.room_id == ^room.id and x.creator_id == parent_as(:u).id and x.active
          ),
      order_by: u.name
    )
    |> Repo.all()
  end

  # Recalculées à chaque écriture : un message corrigé peut nommer quelqu'un
  # d'autre, ou plus personne.
  defp enregistrer_mentions(%Message{} = message, %Room{} = room) do
    from(n in Mention, where: n.message_id == ^message.id) |> Repo.delete_all()
    maintenant = DateTime.utc_now()

    lignes =
      for membre <- mentionnes(message.body, room, message.creator_id),
          do: %{message_id: message.id, user_id: membre.id, inserted_at: maintenant}

    if lignes != [], do: Repo.insert_all(Mention, lignes, on_conflict: :nothing)
    :ok
  end

  ## A room at a glance (D014)

  @doc """
  Combien de membres compte un salon, silencieux compris, et combien sont de
  l'équipe (D029). Un nombre, jamais des noms.
  """
  def room_headcount(%Room{} = room) do
    from(u in User,
      join: m in Membership,
      on: m.user_id == u.id and m.room_id == ^room.id and m.active,
      where: u.active,
      select: {count(u.id), filter(count(u.id), u.role == "administrator")}
    )
    |> Repo.one()
  end

  @doc """
  Le nombre de membres d'un salon se montre-t-il à ce lecteur ? Toujours à
  l'équipe ; aux membres, quand le club est assez grand pour qu'un nombre ne
  désigne personne (D029, réglage `:effectif_visible_a_partir_de`).
  """
  def headcount_visible?(%User{} = reader, room \\ nil) do
    cond do
      User.admin?(reader) ->
        true

      # Le modérateur, dans son salon (D037).
      match?(%Room{}, room) and moderator?(reader, room.id) ->
        true

      seuil = Application.get_env(:kora, :effectif_visible_a_partir_de) ->
        from(u in User,
          where: u.account_id == ^reader.account_id and u.active and u.role != "administrator"
        )
        |> Repo.aggregate(:count) >= seuil

      true ->
        false
    end
  end

  @doc "The active members of a room, by name."
  def room_members(%Room{} = room) do
    from(u in User,
      join: m in Membership,
      on: m.user_id == u.id and m.room_id == ^room.id and m.active,
      where: u.active,
      order_by: u.name
    )
    |> Repo.all()
  end

  @doc """
  Who shows in a room's panel (D018): those who wrote there, the reader, and
  the room's team and moderators even before they write (D030, D037) — a
  member is seen when they take part (D015). In a room whose members are
  visible (D036), or to a moderator of the room (D037): every active member.
  """
  def room_participants(%Room{} = room, %User{} = reader) do
    if Room.members_visible?(room) or moderator?(reader, room.id),
      do:
        [reader | room_members(room)]
        |> Enum.uniq_by(& &1.id)
        |> Enum.sort_by(&String.downcase(&1.name)),
      else: discrete_participants(room, reader)
  end

  defp discrete_participants(%Room{} = room, %User{} = reader) do
    writers =
      from(u in User,
        join: m in Message,
        on: m.creator_id == u.id and m.room_id == ^room.id and m.active,
        where: u.active,
        distinct: true,
        select: u
      )
      |> Repo.all()

    # L'équipe du salon se voit toujours, même avant d'y avoir écrit (D030),
    # et ses modérateurs (D037).
    equipe =
      from(u in User,
        join: m in Membership,
        on: m.user_id == u.id and m.room_id == ^room.id and m.active,
        where: u.active and (u.role == "administrator" or m.moderator)
      )
      |> Repo.all()

    [reader | writers ++ equipe]
    |> Enum.uniq_by(& &1.id)
    |> Enum.sort_by(&String.downcase(&1.name))
  end

  @doc "The latest images of a room, newest first, for its gallery."
  def room_images(%Room{} = room, limit \\ 60) do
    from(a in Attachment,
      join: m in assoc(a, :message),
      where: m.room_id == ^room.id and m.active,
      order_by: [desc: a.id],
      limit: ^limit
    )
    |> Repo.all()
  end

  @doc "A member of the community, for their card — only if active."
  def get_member(%User{account_id: account_id}, id) do
    Repo.get_by(User, id: id, account_id: account_id, active: true)
  end

  ## Notifications

  @doc """
  What a member missed since their last visit and their last digest: the
  rooms with messages from others, and how many. Empty when there is nothing
  new — then no e-mail leaves.
  """
  def digest_for(%User{} = user) do
    since = user.digest_sent_at

    from(m in Membership,
      join: r in assoc(m, :room),
      join: msg in Message,
      on: msg.room_id == r.id and msg.active and msg.creator_id != ^user.id,
      where: m.user_id == ^user.id and m.active and r.active,
      where: msg.inserted_at > coalesce(m.last_read_at, m.inserted_at),
      where:
        is_nil(type(^since, :utc_datetime_usec)) or
          msg.inserted_at > type(^since, :utc_datetime_usec),
      left_join: mine in Message,
      on: mine.id == msg.reply_to_id and mine.creator_id == ^user.id,
      left_join: n in Mention,
      on: n.message_id == msg.id and n.user_id == ^user.id,
      group_by: r.id,
      order_by: [asc: r.position, asc: r.id],
      select: {r, count(msg.id, :distinct), count(mine.id, :distinct), count(n.id, :distinct)}
    )
    |> Repo.all()
    |> Enum.map(fn {room, n, reponses, mentions} ->
      {Room.localize(room, user.locale), n, reponses, mentions}
    end)
    |> nommer_conversations(user)
  end

  # Dans le récapitulatif, une conversation privée se nomme par la personne
  # qui écrit (D030) — jamais par un extrait : le message reste dans le club.
  defp nommer_conversations(lignes, user) do
    nommees =
      lignes
      |> Enum.map(&elem(&1, 0))
      |> avec_interlocuteurs(user)
      |> Map.new(&{&1.id, &1})

    Enum.map(lignes, fn {room, n, reponses, mentions} ->
      room =
        case nommees[room.id] do
          %Room{interlocuteur: %User{name: nom}} = r ->
            %{r | name: nom_conversation(user, nom)}

          _ ->
            room
        end

      {room, n, reponses, mentions}
    end)
  end

  # Hors requête (récapitulatif, job Oban) : la langue du destinataire (D033).
  defp nom_conversation(user, nom),
    do: Kora.Locale.with_user(user, fn -> gettext("Message privé de %{name}", name: nom) end)

  @doc """
  The members who may receive a digest. Not someone the host synchronised
  (D040) who never came: no e-mail from a place they have not opened yet.
  """
  def digest_recipients(account_id) do
    from(u in User,
      where: u.account_id == ^account_id and u.active and u.notify_by_email,
      where: is_nil(u.external_id) or not is_nil(u.last_authenticated_at)
    )
    |> Repo.all()
  end

  def mark_digest_sent(%User{} = user) do
    user |> Ecto.Changeset.change(digest_sent_at: now()) |> Repo.update!()
  end

  defp broadcast(account_id, event),
    do: Phoenix.PubSub.broadcast(Kora.PubSub, topic(account_id), event)

  @doc "Le fil personnel d'un membre : ses conversations privées seulement (D030)."
  def topic_membre(%User{id: id}), do: "user:#{id}"

  def subscribe_membre(%User{} = user),
    do: Phoenix.PubSub.subscribe(Kora.PubSub, topic_membre(user))

  # Un salon se diffuse à toute la communauté ; une conversation privée, à ses
  # deux membres seulement — même un processus serveur d'un tiers ne la voit
  # pas passer (D030).
  defp diffuser(%Room{type: "direct"} = room, event) do
    from(m in Membership, where: m.room_id == ^room.id, select: m.user_id)
    |> Repo.all()
    |> Enum.each(&Phoenix.PubSub.broadcast(Kora.PubSub, "user:#{&1}", event))
  end

  defp diffuser(%Room{} = room, event), do: broadcast(room.account_id, event)

  defp now, do: DateTime.utc_now()
end
