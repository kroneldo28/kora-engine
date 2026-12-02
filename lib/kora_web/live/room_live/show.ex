defmodule KoraWeb.RoomLive.Show do
  @moduledoc """
  A room: its messages, live, and the field to write in.

  The page listens to the whole community, so a message elsewhere marks its
  room as unread without a reload. A member with this page open is "online"
  (`KoraWeb.Presence`) and is spared the e-mail.
  """
  use KoraWeb, :live_view

  alias Kora.{Accounts, Direct, Messaging, Stats, Uploads}
  alias Kora.Accounts.User
  alias Kora.Messaging.{Attachment, Emojis, Room}
  alias KoraWeb.RoomLive.{Bulle, Fil, Vues}

  @max_images 4

  @impl true
  def mount(_params, _session, socket) do
    %{current_account: account, current_user: user} = socket.assigns

    if connected?(socket) do
      Messaging.subscribe(account)
      # Ses conversations privées passent par son fil à lui (D030).
      Messaging.subscribe_membre(user)
      KoraWeb.Presence.track_user(self(), account, user)
    end

    {:ok,
     socket
     |> assign(:rooms, Messaging.list_rooms(user))
     |> assign(:room, nil)
     |> assign(:has_older, false)
     |> assign(:oldest_id, nil)
     |> assign(:error, nil)
     |> assign(:replying_to, nil)
     |> assign(:editing, nil)
     |> assign(:last_message, nil)
     |> assign(:display, %{})
     |> assign(:profile, nil)
     |> assign(:profile_dm, nil)
     |> assign(:epingle, nil)
     |> assign(:moderateur, false)
     |> assign(:moderateurs, MapSet.new())
     |> assign(:peut_epingler, false)
     |> assign(:ecriture, :ok)
     |> assign(:ouvertes, %{salons: true, prives: true})
     |> assign(:panel, nil)
     |> assign(:mentionnables, [])
     |> assign(:vue, nil)
     |> assign(:visible, visible_at_connect(socket))
     |> assign(:confirm_delete, nil)
     |> assign(:badges, Kora.Badges.map(account))
     # Lot 7 : the Patrimoware theme draws the Club like the software around it.
     # Every other theme keeps its markup, untouched.
     |> assign(:pw, account.theme == "patrimoware")
     |> assign_veille(account, user)
     |> assign_form()
     |> stream(:messages, [])
     |> allow_upload(:images,
       accept: Attachment.extensions(),
       max_entries: @max_images,
       max_file_size: Uploads.max_bytes()
     )}
  end

  # « Salons en veille · n → » (lot 7) : the member's archived rooms, and for an
  # administrator the idle ones too — what the page behind the link lists.
  defp assign_veille(socket, account, user) do
    if socket.assigns.pw do
      idle = if User.admin?(user), do: length(Messaging.idle_rooms(account)), else: 0
      assign(socket, :veille, length(Messaging.archived_rooms(user)) + idle)
    else
      assign(socket, :veille, 0)
    end
  end

  @impl true
  def handle_params(%{"id" => id}, _uri, socket) do
    with {id, ""} <- Integer.parse(id),
         %{} = room <- Messaging.get_room(socket.assigns.current_user, id) do
      {:noreply, open_room(socket, room)}
    else
      _ -> {:noreply, push_navigate(socket, to: ~p"/salons")}
    end
  end

  # On a phone, /salons is the list of rooms, as in Jumor; on a computer the
  # list stays on the side and the first room opens (hook SalonParDefaut).
  def handle_params(_params, _uri, socket) do
    socket = socket |> assign(:room, nil) |> assign(:panel, nil)
    {:noreply, open_view(socket, socket.assigns.live_action)}
  end

  # Members, statistics and settings open where the messages are (D018).
  # Every member reaches « en veille »: their archived rooms are there (D035).
  # The idle rooms of the community stay for the administrators (D020).
  defp open_view(socket, :idle) do
    user = socket.assigns.current_user

    socket
    |> assign(:vue, :idle)
    |> assign(:page_title, gettext("%{rooms} en veille", rooms: Kora.Wording.rooms_title()))
    |> assign(:archived, Messaging.archived_rooms(user))
    |> assign(
      :idle,
      if(User.admin?(user), do: Messaging.idle_rooms(socket.assigns.current_account), else: [])
    )
  end

  defp open_view(socket, :members),
    do:
      admin_view(socket, :members, gettext("Membres"), fn s ->
        assign(s, :members, Stats.members(s.assigns.current_account))
      end)

  defp open_view(socket, :stats),
    do:
      admin_view(socket, :stats, gettext("Statistiques"), fn s ->
        s
        |> assign(:overview, Stats.overview(s.assigns.current_account))
        |> assign(:stats_rooms, Stats.rooms(s.assigns.current_account))
      end)

  defp open_view(socket, :settings) do
    socket
    |> assign(:vue, :settings)
    |> assign(:page_title, gettext("Réglages"))
    |> assign(:saved, false)
    |> assign(
      :settings_form,
      to_form(Accounts.change_settings(socket.assigns.current_user), as: :reglages)
    )
  end

  defp open_view(socket, _index),
    do: socket |> assign(:vue, nil) |> assign(:page_title, Kora.Wording.rooms_title())

  defp admin_view(socket, vue, title, load) do
    if User.admin?(socket.assigns.current_user),
      do: socket |> assign(:vue, vue) |> assign(:page_title, title) |> load.(),
      else: push_patch(socket, to: ~p"/salons")
  end

  defp open_room(socket, room) do
    user = socket.assigns.current_user
    # Read before marking the room read: it places the « Nouveaux messages » line.
    last_read_at = Messaging.last_read_at(user, room)

    messages =
      room
      |> Messaging.list_messages()
      |> Fil.decorate(last_read_at: last_read_at, reader_id: user.id)

    socket = if socket.assigns.visible, do: lu(socket, user, room), else: socket

    socket
    |> assign(:room, room)
    |> assign(:vue, nil)
    |> assign(:page_title, room.name)
    |> assign(:error, nil)
    |> assign(:replying_to, nil)
    |> assign(:editing, nil)
    |> assign(:has_older, length(messages) == Messaging.page_size())
    |> assign(:oldest_id, messages |> List.first() |> then(&(&1 && &1.id)))
    |> assign(:last_message, List.last(messages))
    |> assign(:display, remember(%{}, messages))
    |> assign(:panel, nil)
    |> assign(:online_count, online_in(socket, room))
    |> assign(:mentionnables, mentionnables(room, user))
    |> assign(:epingle, if(Room.direct?(room), do: nil, else: Messaging.message_epingle(room)))
    |> assign_moderation(room, user)
    |> assign(:ecriture, ecriture(room, user))
    |> assign(:rooms, mark_room(socket.assigns.rooms, room.id, false))
    |> stream(:messages, messages, reset: true)
  end

  # Les droits de modération du lecteur dans ce salon (D037), relus à chaque
  # ouverture ; le serveur les revérifie à chaque action.
  defp assign_moderation(socket, room, user) do
    socket
    |> assign(:moderateur, not User.admin?(user) and Messaging.moderator?(user, room.id))
    |> assign(:moderateurs, Messaging.moderator_ids(room))
    |> assign(:peut_epingler, Messaging.may_pin?(user, room))
  end

  # Marquer lu, et le dire à la page qui nous contient (D020) : son point vert
  # s'éteint à l'instant, sans attendre la minute suivante. Le message ne porte
  # aucune donnée : c'est un signal, l'hôte redemande lui-même son compte.
  defp lu(socket, user, room) do
    Messaging.mark_read(user, room)
    push_event(socket, "kora:lu", %{})
  end

  # Du nouveau ailleurs que sous les yeux du lecteur : la page qui contient le
  # club redemande son compte tout de suite, au lieu d'attendre son tour (D022).
  defp nouveau(socket, %{creator_id: creator_id}, %{id: id}) when creator_id == id, do: socket
  defp nouveau(socket, _message, _user), do: push_event(socket, "kora:nouveau", %{})

  # A tab reconnecting in the background must not read what arrived meanwhile.
  defp visible_at_connect(socket) do
    if connected?(socket), do: get_connect_params(socket)["visible"] != false, else: false
  end

  # The display flags of each shown message, kept to re-render one after a
  # reaction or an edit without losing its place in its group.
  # Members of the room who have the club open. A count, never names (D015).
  defp online_in(socket, room) do
    online = KoraWeb.Presence.online_user_ids(socket.assigns.current_account)
    room |> Messaging.room_members() |> Enum.count(&MapSet.member?(online, &1.id))
  end

  defp remember(display, messages) do
    Enum.reduce(messages, display, fn m, acc ->
      Map.put(acc, m.id, Map.take(m, [:grouped, :day_label, :first_unread]))
    end)
  end

  defp with_display(socket, message) do
    Map.merge(message, Map.get(socket.assigns.display, message.id, %{}))
  end

  ## Events

  @impl true
  def handle_event("validate", %{"message" => params}, socket) do
    {:noreply, assign(socket, :form, to_form(params, as: :message))}
  end

  def handle_event("send", %{"message" => params}, %{assigns: %{editing: %{} = editing}} = socket) do
    case Messaging.edit_message(socket.assigns.current_user, editing.id, params["body"] || "") do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(:editing, nil)
         |> assign(:error, nil)
         |> assign_form()
         |> push_event("sent", %{})}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :error, first_error(changeset))}

      {:error, _} ->
        {:noreply, assign(socket, :error, gettext("Ce message ne peut plus être modifié."))}
    end
  end

  def handle_event("send", %{"message" => params}, socket) do
    # Archivé depuis l'ouverture de la page (D034) : rien n'est écrit, pas même
    # les images sur le disque.
    if Messaging.room_archived?(socket.assigns.room.id),
      do: {:noreply, archivee(socket)},
      else: envoyer(socket, params)
  end

  def handle_event("react", %{"id" => id, "emoji" => emoji}, socket) do
    Messaging.toggle_reaction(socket.assigns.current_user, to_id(id), emoji)
    {:noreply, socket}
  end

  def handle_event("reply", %{"id" => id}, socket) do
    case Messaging.get_visible_message(socket.assigns.current_user, to_id(id)) do
      nil ->
        {:noreply, socket}

      message ->
        {:noreply,
         socket
         |> assign(:replying_to, message)
         |> assign(:editing, nil)
         |> push_event("focus-composer", %{})}
    end
  end

  def handle_event("cancel-reply", _params, socket) do
    {:noreply, assign(socket, :replying_to, nil)}
  end

  def handle_event("edit", %{"id" => id}, socket) do
    user = socket.assigns.current_user

    case Messaging.get_visible_message(user, to_id(id)) do
      %{creator_id: creator_id} = message when creator_id == user.id ->
        {:noreply,
         socket
         |> assign(:editing, message)
         |> assign(:replying_to, nil)
         |> push_event("fill-composer", %{body: message.body})}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("cancel-edit", _params, socket) do
    {:noreply, socket |> assign(:editing, nil) |> push_event("fill-composer", %{body: ""})}
  end

  # The most active room, never a private conversation: arriving in the club
  # opens a room, even when a private message is the latest news (D030).
  def handle_event("open-first", _params, socket) do
    case Enum.reject(socket.assigns.rooms, &Room.direct?/1) do
      [first | _] -> {:noreply, push_patch(socket, to: ~p"/salons/#{first.id}", replace: true)}
      [] -> {:noreply, socket}
    end
  end

  # Rooms and private messages fold and unfold independently, and the browser
  # remembers it (D030): with the rooms folded, private messages are at the top.
  # Nothing reopens a list on its own — arriving always opens a room, and its
  # list reopening at every visit would undo the reader's choice.
  def handle_event("liste", %{"liste" => cle}, socket) when cle in ["salons", "prives"] do
    ouvertes = Map.update!(socket.assigns.ouvertes, String.to_existing_atom(cle), &(not &1))
    {:noreply, socket |> assign(:ouvertes, ouvertes) |> push_event("kora:listes", ouvertes)}
  end

  def handle_event("listes-memorisees", params, socket) do
    ouvertes =
      for cle <- [:salons, :prives], into: %{} do
        {cle, Map.get(params, Atom.to_string(cle), true) != false}
      end

    {:noreply, assign(socket, :ouvertes, ouvertes)}
  end

  def handle_event("profile", %{"id" => id}, socket) do
    user = socket.assigns.current_user
    membre = Messaging.get_member(user, to_id(id))

    {:noreply,
     socket
     |> assign(:profile, membre)
     |> assign(:profile_dm, membre && etat_dm(user, membre))}
  end

  def handle_event("close-profile", _params, socket),
    do: {:noreply, socket |> assign(:profile, nil) |> assign(:profile_dm, nil)}

  # Écrire en privé depuis la fiche (D030) : la conversation s'ouvre, ou se
  # retrouve, et prend place dans la liste.
  def handle_event("ecrire", %{"id" => id}, socket) do
    user = socket.assigns.current_user

    with %{} = membre <- Messaging.get_member(user, to_id(id)),
         {:ok, room} <- Direct.ouvrir(user, membre) do
      {:noreply,
       socket
       |> assign(:profile, nil)
       |> assign(:profile_dm, nil)
       |> assign(:rooms, Messaging.list_rooms(user))
       |> push_patch(to: ~p"/salons/#{room.id}")}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("bloquer", %{"id" => id}, socket),
    do: {:noreply, blocage(socket, id, &Direct.bloquer/2)}

  def handle_event("debloquer", %{"id" => id}, socket),
    do: {:noreply, blocage(socket, id, &Direct.debloquer/2)}

  # Le message épinglé (D030) : l'équipe seulement, hors conversations privées.
  def handle_event("epingler", %{"id" => id}, socket) do
    Messaging.epingler(socket.assigns.current_user, to_id(id))
    {:noreply, socket}
  end

  def handle_event("desepingler", _params, socket) do
    if socket.assigns.room,
      do: Messaging.desepingler(socket.assigns.current_user, socket.assigns.room)

    {:noreply, socket}
  end

  # The room at a glance (D014), as in Jumor: members, who is here, messages,
  # the gallery of its images.
  def handle_event("panel", _params, socket) do
    room = socket.assigns.room

    {:noreply,
     assign(socket, :panel, %{
       online: online_in(socket, room),
       images: Messaging.room_images(room),
       participants: Messaging.room_participants(room, socket.assigns.current_user),
       effectif:
         if(Messaging.headcount_visible?(socket.assigns.current_user, room),
           do: Messaging.room_headcount(room)
         ),
       # Tous les membres du salon s'affichent (D036, ou au modérateur, D037).
       tous: Room.members_visible?(room) or socket.assigns.moderateur,
       # Qui, parmi les participants affichés, a le club ouvert (D028) : ils
       # sont déjà visibles ; les membres silencieux restent un nombre.
       en_ligne: KoraWeb.Presence.online_user_ids(socket.assigns.current_account)
     })}
  end

  def handle_event("close-panel", _params, socket), do: {:noreply, assign(socket, :panel, nil)}

  def handle_event("save-description", %{"description" => description}, socket) do
    case Messaging.update_description(
           socket.assigns.current_user,
           socket.assigns.room,
           description
         ) do
      {:ok, room} ->
        room = Room.localize(room, socket.assigns.current_user.locale)

        {:noreply,
         socket |> assign(:room, room) |> assign(:rooms, replace_room(socket.assigns.rooms, room))}

      {:error, _} ->
        {:noreply, socket}
    end
  end

  def handle_event("reglages-validate", %{"reglages" => attrs}, socket) do
    changeset = Accounts.change_settings(socket.assigns.current_user, attrs)

    {:noreply,
     socket
     |> assign(:saved, false)
     |> assign(:settings_form, to_form(changeset, action: :validate, as: :reglages))}
  end

  def handle_event("reglages-save", %{"reglages" => attrs}, socket) do
    case Accounts.update_settings(socket.assigns.current_user, attrs) do
      {:ok, user} ->
        {:noreply,
         socket
         |> assign(:current_user, user)
         |> assign(:saved, true)
         |> assign(:settings_form, to_form(Accounts.change_settings(user), as: :reglages))}

      {:error, changeset} ->
        {:noreply, assign(socket, :settings_form, to_form(changeset, as: :reglages))}
    end
  end

  # A room is read only when someone can see it (D018): a tab in the
  # background, a phone in a pocket, leave its messages unread.
  def handle_event("vu", %{"visible" => visible}, socket) do
    socket = assign(socket, :visible, visible)

    if visible && socket.assigns.room do
      Messaging.mark_read(socket.assigns.current_user, socket.assigns.room)

      {:noreply,
       assign(socket, :rooms, mark_room(socket.assigns.rooms, socket.assigns.room.id, false))}
    else
      {:noreply, socket}
    end
  end

  # Deleting asks inside the club, never in a browser dialog (D018).
  def handle_event("ask-delete", %{"id" => id}, socket),
    do: {:noreply, assign(socket, :confirm_delete, to_id(id))}

  def handle_event("cancel-delete", _params, socket),
    do: {:noreply, assign(socket, :confirm_delete, nil)}

  def handle_event("confirm-delete", _params, socket) do
    id = socket.assigns.confirm_delete
    socket = assign(socket, :confirm_delete, nil)

    case id && Messaging.delete_message(socket.assigns.current_user, id) do
      {:ok, _} -> {:noreply, socket}
      _ -> {:noreply, assign(socket, :error, gettext("Ce message ne peut pas être supprimé."))}
    end
  end

  def handle_event("handled", %{"id" => id}, socket) do
    Messaging.toggle_handled(socket.assigns.current_user, to_id(id))
    {:noreply, socket}
  end

  def handle_event("cancel-image", %{"ref" => ref}, socket) do
    {:noreply, cancel_upload(socket, :images, ref)}
  end

  def handle_event("older", _params, socket) do
    %{room: room, oldest_id: oldest_id} = socket.assigns

    older =
      room
      |> Messaging.list_messages(before: oldest_id)
      |> Fil.decorate(reader_id: socket.assigns.current_user.id)

    socket =
      older
      |> Enum.reverse()
      |> Enum.reduce(socket, fn m, acc -> stream_insert(acc, :messages, m, at: 0) end)

    {:noreply,
     socket
     |> assign(:display, remember(socket.assigns.display, older))
     |> assign(:has_older, length(older) == Messaging.page_size())
     |> assign(:oldest_id, older |> List.first() |> then(&(&1 && &1.id)) || oldest_id)}
  end

  ## Broadcasts

  @impl true
  def handle_info({:message_created, message}, socket) do
    %{room: room, current_user: user} = socket.assigns

    if room && message.room_id == room.id do
      socket =
        if socket.assigns.visible do
          lu(socket, user, room)
        else
          # Arrived while nobody looked: the room stays new for this member.
          socket
          |> update(
            :rooms,
            &mark_room(&1, room.id, message.creator_id != user.id, me_nomme?(message, user))
          )
          |> nouveau(message, user)
        end

      socket = update(socket, :rooms, &remonter(&1, room.id, message.inserted_at))

      [message] =
        Fil.decorate([message], previous: socket.assigns.last_message, reader_id: user.id)

      {:noreply,
       socket
       |> assign(:last_message, message)
       |> assign(:display, remember(socket.assigns.display, [message]))
       |> stream_insert(:messages, message)}
    else
      {:noreply,
       socket
       |> compter(message, user)
       |> update(:rooms, &remonter(&1, message.room_id, message.inserted_at))
       |> nouveau(message, user)}
    end
  end

  def handle_info({:message_updated, message}, socket) do
    if socket.assigns.room && message.room_id == socket.assigns.room.id do
      {:noreply, stream_insert(socket, :messages, with_display(socket, message))}
    else
      {:noreply, socket}
    end
  end

  # A deletion can leave a bubble without its author's name above it: the
  # room is redrawn, which also recomputes the groups.
  def handle_info({:message_deleted, message}, socket) do
    %{room: room} = socket.assigns

    if room && message.room_id == room.id do
      messages =
        room
        |> Messaging.list_messages()
        |> Fil.decorate(reader_id: socket.assigns.current_user.id)

      {:noreply,
       socket
       |> assign(:last_message, List.last(messages))
       |> assign(:display, remember(%{}, messages))
       |> assign(:has_older, length(messages) == Messaging.page_size())
       |> assign(:oldest_id, messages |> List.first() |> then(&(&1 && &1.id)))
       |> stream(:messages, messages, reset: true)}
    else
      {:noreply, socket}
    end
  end

  def handle_info({:room_pinned, room_id}, socket) do
    %{room: room, current_user: user} = socket.assigns

    if room && room.id == room_id do
      room = Messaging.get_room(user, room_id)

      {:noreply,
       socket
       |> assign(:room, room)
       |> assign(:epingle, Messaging.message_epingle(room))
       |> assign(:peut_epingler, Messaging.may_pin?(user, room))}
    else
      {:noreply, socket}
    end
  end

  def handle_info(_other, socket), do: {:noreply, socket}

  ## Helpers

  defp envoyer(socket, params) do
    case store_images(socket) do
      {:ok, attachments} ->
        {:noreply, post(socket, params, attachments)}

      {:error, :not_an_image} ->
        {:noreply,
         assign(
           socket,
           :error,
           gettext("Une des pièces jointes n'est pas une image lisible : JPEG, PNG, WebP ou GIF.")
         )}
    end
  end

  # Le salon vient d'être archivé (D034) : la saisie disparaît, le bandeau dit pourquoi.
  defp archivee(socket) do
    socket
    |> assign(:room, %{socket.assigns.room | archived_at: DateTime.utc_now(:second)})
    |> assign(:ecriture, {:error, :archived})
  end

  # Ids come as text from phx-value-*, as integers from JS.push values.
  defp to_id(id) when is_integer(id), do: id
  defp to_id(id) when is_binary(id), do: String.to_integer(id)

  defp post(socket, params, attachments) do
    %{current_user: user, room: room} = socket.assigns

    attrs = %{
      "body" => params["body"] || "",
      "client_message_id" => params["client_message_id"],
      "reply_to_id" => socket.assigns.replying_to && socket.assigns.replying_to.id
    }

    case Messaging.create_message(user, room, attrs, attachments) do
      {:ok, _message} ->
        socket
        |> assign(:error, nil)
        |> assign(:replying_to, nil)
        |> assign_form()
        |> push_event("sent", %{})

      {:error, {:direct_refuse, raison}} ->
        socket |> assign(:error, refus_texte(raison)) |> assign(:ecriture, {:error, raison})

      {:error, :archived} ->
        archivee(socket)

      {:error, %Ecto.Changeset{} = changeset} ->
        if Messaging.duplicate?(changeset),
          do: assign_form(socket),
          else: assign(socket, :error, first_error(changeset))

      {:error, _} ->
        assign(socket, :error, gettext("Ce message n'a pas pu partir."))
    end
  end

  # A private conversation someone has just opened is not in the list yet: the
  # list is read again, and already counts this message (D030). Counting it
  # once more showed « 2 » for a single message.
  defp compter(socket, message, user) do
    if Enum.any?(socket.assigns.rooms, &(&1.id == message.room_id)) do
      unread = message.creator_id != user.id
      update(socket, :rooms, &mark_room(&1, message.room_id, unread, me_nomme?(message, user)))
    else
      assign(socket, :rooms, Messaging.list_rooms(user))
    end
  end

  # Peut-on encore écrire dans cette conversation privée ? Un blocage ou un
  # refus posé depuis s'applique aussi à elle (D030).
  defp ecriture(%Room{archived_at: %DateTime{}}, _user), do: {:error, :archived}

  defp ecriture(%Room{type: "direct"} = room, user) do
    case Direct.interlocuteur(room, user) do
      nil -> {:error, :inactif}
      autre -> Direct.peut_ecrire(user, autre)
    end
  end

  defp ecriture(_room, _user), do: :ok

  defp etat_dm(user, membre) do
    %{
      ecrire: Direct.peut_ecrire(user, membre),
      bloque: Direct.bloque?(user, membre),
      bloquable: membre.id != user.id and not User.admin?(membre)
    }
  end

  defp blocage(socket, id, action) do
    user = socket.assigns.current_user

    case Messaging.get_member(user, to_id(id)) do
      nil ->
        socket

      membre ->
        action.(user, membre)

        socket
        |> assign(:profile_dm, etat_dm(user, membre))
        |> recalculer_ecriture()
    end
  end

  defp recalculer_ecriture(%{assigns: %{room: nil}} = socket), do: socket

  defp recalculer_ecriture(%{assigns: %{room: room, current_user: user}} = socket),
    do: assign(socket, :ecriture, ecriture(room, user))

  @doc "Pourquoi on ne peut pas écrire en privé, en clair (D030)."
  def refus_texte(:bloque), do: gettext("Cette personne ne reçoit plus vos messages privés.")

  def refus_texte(:vous_bloquez),
    do: gettext("Vous avez bloqué cette personne. Débloquez-la depuis sa fiche pour lui écrire.")

  def refus_texte(:refuse),
    do: gettext("Cette personne ne reçoit de messages privés que de l'équipe.")

  def refus_texte(:vous_refusez),
    do:
      gettext(
        "Vous avez choisi de ne recevoir de messages privés que de l'équipe : changez-le dans vos réglages pour écrire aux membres."
      )

  def refus_texte(:invisible),
    do:
      gettext(
        "Vous pourrez lui écrire quand elle aura écrit dans un %{room} que vous partagez.",
        room: Kora.Wording.room()
      )

  def refus_texte(:archived), do: archive_texte()

  def refus_texte(_), do: gettext("Cette conversation n'est plus ouverte.")

  @doc "Le bandeau d'un salon archivé (D034), avec le mot de l'instance."
  def archive_texte,
    do:
      gettext("Ce %{room} est archivé : vous pouvez relire les messages, mais plus en écrire.",
        room: Kora.Wording.room()
      )

  defp assign_form(socket) do
    assign(
      socket,
      :form,
      to_form(%{"body" => "", "client_message_id" => Ecto.UUID.generate()}, as: :message)
    )
  end

  defp replace_room(rooms, room),
    do:
      Enum.map(rooms, fn r ->
        if r.id == room.id,
          do: %{
            room
            | unread: r.unread,
              unread_count: r.unread_count,
              mention_count: r.mention_count
          },
          else: r
      end)

  # Le salon qui reçoit un message remonte en tête, sans recharger la liste (D023).
  defp remonter(rooms, room_id, at) do
    case Enum.split_with(rooms, &(&1.id == room_id)) do
      {[salon], autres} -> [%{salon | last_active_at: at} | autres]
      _ -> rooms
    end
  end

  defp mark_room(rooms, room_id, unread, nomme \\ false) do
    Enum.map(rooms, fn r ->
      cond do
        r.id != room_id ->
          r

        unread ->
          %{
            r
            | unread: true,
              unread_count: r.unread_count + 1,
              mention_count: r.mention_count + if(nomme, do: 1, else: 0)
          }

        true ->
          %{r | unread: false, unread_count: 0, mention_count: 0}
      end
    end)
  end

  # Ceux qu'on peut nommer dans ce salon, sauf soi (D027) : ceux qui y ont
  # écrit, donc déjà visibles (D015), ou tous ses membres si le salon les
  # montre (D036). Le nom complet s'affiche dans la liste ; `mention` est le
  # texte inséré, le nom court s'il n'est qu'à ce membre dans le salon, soi
  # compris (D042).
  defp mentionnables(room, user) do
    membres = Messaging.nommables(room)
    textes = Messaging.noms_de_mention(Enum.uniq_by([user | membres], & &1.id))

    membres
    |> Enum.reject(&(&1.id == user.id))
    |> Enum.map(&%{id: &1.id, nom: &1.name, mention: textes[&1.id]})
  end

  # Le message nomme-t-il ce lecteur ? (D027)
  defp me_nomme?(%{mentions: mentions}, user) when is_list(mentions),
    do: Enum.any?(mentions, &(&1.user_id == user.id))

  defp me_nomme?(_message, _user), do: false

  defp store_images(socket) do
    results =
      consume_uploaded_entries(socket, :images, fn %{path: path}, entry ->
        {:ok, Uploads.store(path, entry.client_name)}
      end)

    case Enum.split_with(results, &match?({:ok, _}, &1)) do
      {ok, []} -> {:ok, Enum.map(ok, fn {:ok, a} -> a end)}
      _ -> {:error, :not_an_image}
    end
  end

  defp first_error(changeset) do
    case changeset.errors do
      [{_field, {msg, opts}} | _] -> KoraWeb.CoreComponents.translate_error({msg, opts})
      _ -> gettext("Ce message n'a pas pu partir. Réessayez.")
    end
  end

  defp upload_error_text(:too_large), do: gettext("Cette image dépasse 10 Mo.")

  defp upload_error_text(:too_many_files),
    do:
      ngettext(
        "%{count} image au plus par message.",
        "%{count} images au plus par message.",
        @max_images
      )

  defp upload_error_text(:not_accepted),
    do: gettext("Seules les images JPEG, PNG, WebP ou GIF passent.")

  defp upload_error_text(_), do: gettext("Cette image n'a pas pu être jointe.")

  ## Render

  @impl true
  def render(assigns) do
    ~H"""
    <div id="club" class="h-dvh flex flex-col sm:flex-row bg-base-100">
      <nav
        id="colonne-salons"
        aria-label={Kora.Wording.rooms_title()}
        class={[
          "shrink-0 flex-col border-base-300 bg-base-200 sm:flex sm:w-64 sm:border-r",
          (@room || @vue) && "hidden",
          !(@room || @vue) && "flex flex-1 sm:flex-none"
        ]}
      >
        <p id="titre-club" class="px-4 pt-5 pb-3 font-heading font-semibold text-primary">
          {if @pw, do: gettext("Le Club"), else: @current_account.name}
        </p>
        <%!-- Lot 7 : the administrators' three views, as tabs under the title. --%>
        <div
          :if={@pw and User.admin?(@current_user)}
          id="onglets-club"
          class="flex gap-0.5 px-3 pb-3"
        >
          <.link
            patch={~p"/salons"}
            aria-current={@vue not in [:members, :stats] && "page"}
            class="onglet-club"
          >
            {Kora.Wording.rooms_title()}
          </.link>
          <.link patch={~p"/membres"} aria-current={@vue == :members && "page"} class="onglet-club">
            {gettext("Membres")}
          </.link>
          <.link
            patch={~p"/statistiques"}
            aria-current={@vue == :stats && "page"}
            class="onglet-club"
          >
            {gettext("Statistiques")}
          </.link>
        </div>
        <%!-- Two lists, each folded on its own (D030): the rooms are already many. --%>
        <div class="flex flex-1 flex-col overflow-y-auto px-2">
          <div id="listes-memoire" phx-hook="Listes" class="hidden"></div>
          <.entete_liste
            cle="salons"
            titre={Kora.Wording.rooms_title()}
            ouverte={@ouvertes.salons}
            rooms={Enum.reject(@rooms, &Room.direct?/1)}
          />
          <ul :if={@ouvertes.salons} id="liste-salons" class="flex flex-col gap-1 pb-2">
            <li :for={r <- Enum.reject(@rooms, &Room.direct?/1)}>
              <.lien_salon r={r} room={@room} pw={@pw} />
            </li>
          </ul>
          <.entete_liste
            cle="prives"
            titre={gettext("Messages privés")}
            ouverte={@ouvertes.prives}
            rooms={Enum.filter(@rooms, &Room.direct?/1)}
          />
          <ul :if={@ouvertes.prives} id="liste-prives" class="flex flex-col gap-1 pb-2">
            <li :for={r <- Enum.filter(@rooms, &Room.direct?/1)}>
              <.lien_salon r={r} room={@room} pw={@pw} />
            </li>
            <li
              :if={not Enum.any?(@rooms, &Room.direct?/1)}
              class="px-3 py-2 text-sm text-base-content/70"
            >
              {gettext(
                "Aucune conversation pour l'instant. Pour écrire à un membre, ouvrez sa fiche en cliquant sur son nom."
              )}
            </li>
          </ul>
        </div>
        <div id="liens-bas" class="flex flex-col gap-1 border-t border-base-300 px-2 py-3 text-sm">
          <.link
            patch={~p"/salons-en-veille"}
            class={[
              "rounded-field px-3 py-2 hover:bg-base-100",
              @vue == :idle && "bg-base-100 font-semibold"
            ]}
          >
            {gettext("%{rooms} en veille", rooms: Kora.Wording.rooms_title())}<span :if={@pw}>{" · #{@veille} "}<span aria-hidden="true">→</span></span>
          </.link>
          <.link
            :if={User.admin?(@current_user) and not @pw}
            patch={~p"/membres"}
            class={[
              "rounded-field px-3 py-2 hover:bg-base-100",
              @vue == :members && "bg-base-100 font-semibold"
            ]}
          >
            {gettext("Membres")}
          </.link>
          <.link
            :if={User.admin?(@current_user) and not @pw}
            patch={~p"/statistiques"}
            class={[
              "rounded-field px-3 py-2 hover:bg-base-100",
              @vue == :stats && "bg-base-100 font-semibold"
            ]}
          >
            {gettext("Statistiques")}
          </.link>
          <.link
            patch={~p"/reglages"}
            class={[
              "rounded-field px-3 py-2 hover:bg-base-100",
              @vue == :settings && "bg-base-100 font-semibold"
            ]}
          >
            {gettext("Réglages")}
          </.link>
          <a
            :if={Layouts.host_url()}
            href={Layouts.host_url()}
            target="_top"
            class="retour-hote rounded-field px-3 py-2 hover:bg-base-100"
          >
            {gettext("← Retour à %{host}", host: Layouts.host_name())}
          </a>
        </div>
      </nav>

      <%!-- min-w-0: a flex item never shrinks below its content otherwise, and one
           line held on a single row (the pinned excerpt) widened the whole room. --%>
      <section
        :if={@room}
        class="flex-1 min-w-0 min-h-0 flex flex-col"
        aria-labelledby="titre-salon"
      >
        <header
          id="entete-salon"
          class="flex items-start gap-2 px-3 sm:px-6 py-3 border-b border-base-300"
        >
          <.link
            :if={!@pw}
            patch={~p"/salons"}
            class="btn btn-ghost btn-sm btn-square -ml-1 sm:hidden"
            aria-label={gettext("Tous les %{rooms}", rooms: Kora.Wording.rooms())}
          >
            <.icon name="hero-chevron-left" class="size-5" />
          </.link>
          <%!-- Lot 7, on a phone: « ← Salons », written. --%>
          <.link :if={@pw} patch={~p"/salons"} class="retour-salons sm:hidden">
            <span aria-hidden="true">←</span> {Kora.Wording.rooms_title()}
          </.link>
          <div :if={@room.interlocuteur} class="flex min-w-0 flex-1 items-center gap-3">
            <button
              type="button"
              phx-click="profile"
              phx-value-id={@room.interlocuteur.id}
              class="shrink-0 cursor-pointer"
              aria-label={gettext("Fiche de %{name}", name: @room.interlocuteur.name)}
            >
              <Bulle.avatar user={@room.interlocuteur} />
            </button>
            <div class="min-w-0">
              <h1 id="titre-salon" class="truncate font-heading text-lg font-semibold">
                {@room.interlocuteur.name}
              </h1>
              <p class="text-sm text-base-content/75">
                {gettext("Conversation privée : visible de vous deux seulement.")}
              </p>
            </div>
          </div>
          <div :if={!@room.interlocuteur} class="min-w-0 flex-1">
            <h1 id="titre-salon" class="font-heading text-lg font-semibold">
              <span :if={@pw} aria-hidden="true" class="diese">#</span>
              {if @pw, do: @room.name, else: titre_salon(@room.name)}
            </h1>
            <p :if={@room.description} class="text-sm text-base-content/75">{@room.description}</p>
          </div>
          <button
            :if={!@room.interlocuteur}
            type="button"
            phx-click="panel"
            class="bouton-infos btn btn-ghost btn-sm shrink-0 cursor-pointer gap-1.5"
            aria-label={
              gettext("Infos du %{room}, %{count} en ligne",
                room: Kora.Wording.room(),
                count: @online_count
              )
            }
          >
            <span class="size-2 rounded-full bg-success" aria-hidden="true"></span>
            <span class="tabular-nums">{@online_count}</span>
            <span class="hidden sm:inline">{gettext("en ligne · Infos")}</span>
          </button>
        </header>

        <%!-- Un salon archivé par l'hôte (D034) : on le relit, on n'y écrit plus. --%>
        <p
          :if={Room.archived?(@room)}
          id="bandeau-archive"
          role="status"
          class="flex items-start gap-2 border-b border-base-300 bg-base-200 px-4 sm:px-6 py-2.5 text-sm"
        >
          <.icon name="hero-archive-box" class="mt-0.5 size-4 shrink-0" />
          <span>{archive_texte()}</span>
        </p>

        <%!-- Le message épinglé (D030) : toujours en haut, en entier sur demande. --%>
        <div
          :if={@epingle}
          id="bandeau-epingle"
          class="flex items-start gap-3 border-b border-base-300 bg-base-200 px-4 sm:px-6 py-2.5"
        >
          <.icon name="hero-bookmark" class="mt-0.5 size-4 shrink-0 text-primary" />
          <details class="min-w-0 flex-1 text-sm">
            <summary class="cursor-pointer list-none">
              <span class="font-semibold">{gettext("Épinglé")}</span>
              <span class="ml-1 text-base-content/70">· {@epingle.creator.name}</span>
              <span class="block truncate text-base-content/85">{Bulle.extrait(@epingle)}</span>
            </summary>
            <div class="mt-1 text-base-content/90">
              <Bulle.corps message={@epingle} current_user={@current_user} />
            </div>
          </details>
          <button
            :if={@peut_epingler and not Room.archived?(@room)}
            type="button"
            phx-click="desepingler"
            class="btn btn-ghost btn-xs shrink-0"
          >
            {gettext("Retirer")}
          </button>
        </div>

        <div id="fil" phx-hook="Fil" class="flex-1 min-h-0 overflow-y-auto px-4 sm:px-6 py-4">
          <div :if={@has_older} class="mb-4 text-center">
            <button type="button" phx-click="older" class="btn btn-sm btn-ghost">
              {gettext("Messages plus anciens")}
            </button>
          </div>
          <ol id="messages" phx-update="stream" class="flex flex-col gap-0.5">
            <li
              :for={{dom_id, m} <- @streams.messages}
              id={dom_id}
              class="rounded-xl transition-colors duration-700 [&.eclaire]:bg-accent/20"
            >
              <Bulle.bulle
                message={m}
                current_user={@current_user}
                badges={@badges}
                epinglable={@peut_epingler}
                moderateur={@moderateur}
                moderateurs={@moderateurs}
                lecture_seule={Room.archived?(@room)}
                plat={@pw}
              />
            </li>
          </ol>
          <p id="fil-vide" class="hidden text-sm text-base-content/75">
            {if @room.admins_only,
              do:
                gettext(
                  "Aucune annonce pour l'instant. Les nouveautés et les messages de l'équipe arriveront ici."
                ),
              else:
                gettext(
                  "Aucun message pour l'instant. Écrivez le premier : une question, une remarque, une capture d'écran suffit."
                )}
          </p>
        </div>

        <p
          :if={@room.admins_only and not User.admin?(@current_user)}
          class="border-t border-base-300 px-4 sm:px-6 py-4 text-sm text-base-content/75"
        >
          {gettext(
            "Ici, seule l'équipe publie. Réagissez avec un emoji, ou écrivez-nous dans le salon des retours."
          )}
        </p>
        <p
          :if={@ecriture != :ok and @ecriture != {:error, :archived}}
          class="border-t border-base-300 px-4 sm:px-6 py-4 text-sm text-base-content/75"
        >
          {refus_texte(elem(@ecriture, 1))}
        </p>
        <.form
          :if={@ecriture == :ok and (!@room.admins_only or User.admin?(@current_user))}
          for={@form}
          id="composer"
          phx-change="validate"
          phx-submit="send"
          phx-hook="Composer"
          phx-drop-target={@uploads.images.ref}
          data-membres={Jason.encode!(@mentionnables)}
          class="relative border-t border-base-300 px-4 sm:px-6 py-3"
        >
          <%!-- La liste des membres à mentionner (D027), dessinée par le hook. --%>
          <ul
            id="mentions-liste"
            phx-update="ignore"
            role="listbox"
            aria-label={gettext("Membres à mentionner")}
            class="absolute left-4 z-30 hidden overflow-y-auto rounded-box border border-base-300 bg-base-100 p-1 text-sm"
            style="bottom: calc(100% + 4px); top: auto; width: 16rem; max-height: 14rem;"
          >
          </ul>
          <div
            :if={@replying_to}
            class="mb-2 flex items-start gap-2 rounded-field border border-base-300 bg-base-200 px-3 py-2 text-sm"
          >
            <div class="min-w-0 flex-1">
              <p class="text-xs font-semibold">
                {gettext("Réponse à %{name}", name: @replying_to.creator.name)}
              </p>
              <p class="truncate text-base-content/75">{Bulle.extrait(@replying_to)}</p>
            </div>
            <button
              type="button"
              phx-click="cancel-reply"
              class="btn btn-ghost btn-xs"
              aria-label={gettext("Ne plus répondre")}
            >
              ×
            </button>
          </div>
          <div
            :if={@editing}
            class="mb-2 flex items-center gap-2 rounded-field border border-warning/40 bg-warning/10 px-3 py-2 text-sm"
          >
            <p class="flex-1">
              <span class="font-semibold">{gettext("Modification")}</span> {gettext(
                "de votre message"
              )}
            </p>
            <button type="button" phx-click="cancel-edit" class="btn btn-ghost btn-xs">
              {gettext("Annuler")}
            </button>
          </div>
          <div
            :if={@error}
            role="alert"
            class="mb-2 rounded-field border border-error/30 bg-error/10 px-3 py-2 text-sm"
          >
            <span class="font-semibold">{gettext("Pas envoyé :")} </span>{@error}
          </div>
          <div
            :for={err <- upload_errors(@uploads.images)}
            role="alert"
            class="mb-2 rounded-field border border-error/30 bg-error/10 px-3 py-2 text-sm"
          >
            {upload_error_text(err)}
          </div>

          <ul :if={@uploads.images.entries != []} class="mb-2 flex flex-wrap gap-2">
            <li :for={entry <- @uploads.images.entries} class="relative">
              <.live_img_preview
                entry={entry}
                class="h-16 w-16 rounded-field border border-base-300 object-cover"
              />
              <button
                type="button"
                phx-click="cancel-image"
                phx-value-ref={entry.ref}
                class="absolute -top-2 -right-2 btn btn-xs btn-circle"
                aria-label={gettext("Retirer %{filename}", filename: entry.client_name)}
              >
                ×
              </button>
              <p
                :for={err <- upload_errors(@uploads.images, entry)}
                class="text-xs text-error max-w-16"
              >
                {upload_error_text(err)}
              </p>
            </li>
          </ul>

          <input
            type="hidden"
            name={@form[:client_message_id].name}
            value={@form[:client_message_id].value}
          />
          <div class="flex items-end gap-2">
            <button
              type="button"
              phx-click={JS.dispatch("kora:pick", detail: %{mode: "insert"})}
              class={[
                "btn btn-ghost btn-square shrink-0",
                !Application.get_env(:kora, :phone_emoji_button) && "hidden sm:inline-flex"
              ]}
              title={gettext("Insérer un emoji")}
              aria-label={gettext("Insérer un emoji")}
            >
              <.icon name="hero-face-smile" class="size-5" />
            </button>
            <label
              :if={!@editing}
              class="btn btn-ghost btn-square shrink-0"
              title={gettext("Joindre des images")}
            >
              <.icon name="hero-photo" class="size-5" />
              <span class="sr-only">{gettext("Joindre des images")}</span>
              <.live_file_input upload={@uploads.images} class="sr-only" />
            </label>
            <label class="flex-1">
              <span class="sr-only">
                {gettext("Votre message dans %{room_name}", room_name: @room.name)}
              </span>
              <textarea
                id="composer-body"
                name={@form[:body].name}
                rows="1"
                placeholder={
                  if @pw and !@room.interlocuteur,
                    do: gettext("Écrire dans # %{room_name}…", room_name: @room.name),
                    else: gettext("Écrire un message")
                }
                class="textarea textarea-bordered w-full min-h-11 max-h-48 resize-none leading-snug text-base"
              >{Phoenix.HTML.Form.normalize_value("textarea", @form[:body].value)}</textarea>
            </label>
            <button
              type="submit"
              class="btn btn-primary shrink-0"
              phx-disable-with={gettext("Envoi…")}
            >
              {if @editing, do: gettext("Enregistrer"), else: gettext("Envoyer")}
            </button>
          </div>
          <p class="mt-1 hidden sm:block text-xs text-base-content/60">
            {gettext(
              "Entrée pour envoyer, Maj + Entrée pour aller à la ligne. **gras** (⌘B), *italique* (⌘I), « - » en début de ligne pour une liste. Collez ou déposez une image pour la joindre."
            )}
          </p>
        </.form>
        <.selecteur_emoji current_user={@current_user} />
        <.panneau
          :if={@panel}
          panel={@panel}
          room={@room}
          current_user={@current_user}
          badges={@badges}
          moderateur={@moderateur}
          moderateurs={@moderateurs}
        />
      </section>

      <section
        :if={!@room && @vue}
        class="flex-1 min-w-0 min-h-0 flex flex-col"
        aria-labelledby="titre-vue"
      >
        <header class="flex items-center gap-2 border-b border-base-300 px-3 py-3 sm:px-6">
          <.link
            patch={~p"/salons"}
            class="btn btn-ghost btn-sm btn-square -ml-1 sm:hidden"
            aria-label={gettext("Tous les %{rooms}", rooms: Kora.Wording.rooms())}
          >
            <.icon name="hero-chevron-left" class="size-5" />
          </.link>
          <h1 id="titre-vue" class="font-heading text-lg font-semibold">{@page_title}</h1>
        </header>
        <div class="flex-1 min-h-0 overflow-y-auto px-4 py-4 sm:px-6">
          <Vues.veille
            :if={@vue == :idle}
            rooms={@idle}
            archived={@archived}
            admin={User.admin?(@current_user)}
          />
          <Vues.membres :if={@vue == :members} members={@members} badges={@badges} pw={@pw} />
          <Vues.statistiques
            :if={@vue == :stats}
            overview={@overview}
            rooms={@stats_rooms}
            pw={@pw}
          />
          <Vues.reglages
            :if={@vue == :settings}
            form={@settings_form}
            current_user={@current_user}
            saved={@saved}
          />
        </div>
      </section>

      <section
        :if={!@room && !@vue}
        id="salon-par-defaut"
        phx-hook="SalonParDefaut"
        class="hidden flex-1 items-center justify-center p-6 sm:flex"
      >
        <p class="text-base-content/75">
          {gettext("Choisissez un %{room}.", room: Kora.Wording.room())}
        </p>
      </section>
      <.fiche
        :if={@profile}
        member={@profile}
        badge={@badges[@profile.id]}
        dm={@profile_dm}
        current_user={@current_user}
      />
      <.confirmation :if={@confirm_delete} />
    </div>
    """
  end

  # One picker for the whole room, placed by the EmojiPicker hook next to the
  # button that opened it: reacting to a message, or inserting in the field.
  defp selecteur_emoji(assigns) do
    # Au teint du lecteur (D037).
    assigns = assign(assigns, :groupes, Emojis.groups(Emojis.tone_for(assigns.current_user)))

    ~H"""
    <div
      id="selecteur-emoji"
      phx-hook="EmojiPicker"
      role="dialog"
      aria-label={gettext("Choisir un emoji")}
      hidden
      class="fixed z-50 w-72 max-w-[calc(100vw-16px)] max-h-[60vh] overflow-y-auto rounded-box border border-base-300 bg-base-100 p-2"
    >
      <div :for={{titre, emojis} <- @groupes} class="mb-1">
        <p class="px-1 pt-1 text-[11px] font-medium uppercase tracking-wide text-base-content/60">
          {Gettext.gettext(KoraWeb.Gettext, titre)}
        </p>
        <div class="grid grid-cols-8">
          <button
            :for={emoji <- emojis}
            type="button"
            data-emoji={emoji}
            class="rounded-md p-1 text-xl hover:bg-base-200"
          >
            {emoji}
          </button>
        </div>
      </div>
    </div>
    """
  end

  attr :panel, :map, required: true
  attr :badges, :map, default: %{}
  attr :room, :map, required: true
  attr :current_user, :map, required: true
  # Le lecteur modère ce salon (D037), et qui le modère.
  attr :moderateur, :boolean, default: false
  attr :moderateurs, :any, default: MapSet.new()

  # No list of members (D015, Ronel): someone is seen when they write. A
  # room computed from the patrimony would otherwise say who owns what, where.
  # Unless the host shows the members of the room (D036): then all of them.
  defp panneau(assigns) do
    ~H"""
    <div class="fixed inset-0 z-40 flex justify-end bg-black/20">
      <aside
        class="h-full w-full max-w-sm overflow-y-auto border-l border-base-300 bg-base-100 p-5"
        phx-click-away="close-panel"
        role="dialog"
        aria-labelledby="titre-panneau"
      >
        <div class="flex items-start justify-between gap-3">
          <h2 id="titre-panneau" class="font-heading text-lg font-semibold">{@room.name}</h2>
          <button
            type="button"
            phx-click="close-panel"
            class="btn btn-ghost btn-sm"
            aria-label={gettext("Fermer")}
          >
            ×
          </button>
        </div>
        <p
          :if={@room.description && !description_modifiable?(@room, @current_user, @moderateur)}
          class="mt-1 whitespace-pre-line text-sm text-base-content/75"
        >
          {@room.description}
        </p>
        <%!-- Tenue par l'hôte (D037) : on la lit, on ne la modifie pas ici. --%>
        <p
          :if={Room.description_by_host?(@room)}
          id="description-hote"
          class="mt-1 text-xs text-base-content/60"
        >
          {gettext("Description tenue par %{host}", host: Layouts.host_name())}
        </p>
        <.form
          :if={description_modifiable?(@room, @current_user, @moderateur)}
          for={%{}}
          phx-submit="save-description"
          class="mt-3 flex flex-col gap-2"
        >
          <label for="description-salon" class="text-xs font-semibold">
            {gettext("Description du %{room}", room: Kora.Wording.room())}
          </label>
          <textarea
            id="description-salon"
            name="description"
            maxlength="200"
            rows="3"
            class="textarea textarea-bordered w-full text-sm"
          >{@room.description}</textarea>
          <button
            type="submit"
            class="btn btn-sm btn-primary self-start"
            phx-disable-with={gettext("Enregistrement…")}
          >
            {gettext("Enregistrer la description")}
          </button>
        </.form>

        <dl class={[
          "mt-5 grid gap-2 text-center",
          if(@panel.effectif, do: "grid-cols-3", else: "grid-cols-2")
        ]}>
          <div class="rounded-field border border-base-300 px-2 py-3">
            <dt class="text-xs text-base-content/70">{gettext("En ligne")}</dt>
            <dd class="font-heading text-xl font-semibold tabular-nums">{@panel.online}</dd>
          </div>
          <div class="rounded-field border border-base-300 px-2 py-3">
            <dt class="text-xs text-base-content/70">{gettext("Messages")}</dt>
            <dd class="font-heading text-xl font-semibold tabular-nums">{@room.messages_count}</dd>
          </div>
          <div :if={@panel.effectif} class="rounded-field border border-base-300 px-2 py-3">
            <dt class="text-xs text-base-content/70">{gettext("Membres")}</dt>
            <dd class="font-heading text-xl font-semibold tabular-nums">
              {elem(@panel.effectif, 0)}
            </dd>
          </div>
        </dl>
        <p :if={@panel.effectif} class="mt-1.5 text-xs text-base-content/70">
          {ngettext(
            "%{count} membres dans ce %{room}, silencieux compris, dont %{team} de l'équipe.",
            "%{count} membres dans ce %{room}, silencieux compris, dont %{team} de l'équipe.",
            elem(@panel.effectif, 0),
            room: Kora.Wording.room(),
            team: elem(@panel.effectif, 1)
          )}
          <span :if={User.admin?(@current_user)}>
            {gettext("Visible de l'équipe seulement pour l'instant.")}
          </span>
          <span :if={@moderateur}>
            {gettext("Visible de l'équipe et des modérateurs du %{room} seulement.",
              room: Kora.Wording.room()
            )}
          </span>
        </p>
        <section class="mt-5">
          <h3 class="text-sm font-semibold">{gettext("Participants")}</h3>
          <p :if={!@panel.tous} class="mt-1 text-xs text-base-content/70">
            {gettext(
              "Ceux qui ont écrit ici, et vous ; un point vert marque ceux qui sont là en ce moment. Les autres membres restent discrets tant qu'ils n'écrivent pas."
            )}
          </p>
          <p :if={@panel.tous} class="mt-1 text-xs text-base-content/70">
            {gettext(
              "Tous les membres du %{room} ; un point vert marque ceux qui sont là en ce moment.",
              room: Kora.Wording.room()
            )}
          </p>
          <ul class="mt-2 flex flex-col gap-1">
            <li :for={m <- @panel.participants}>
              <button
                type="button"
                phx-click="profile"
                phx-value-id={m.id}
                class="flex w-full cursor-pointer items-center gap-2 rounded-field px-2 py-1.5 text-left text-sm hover:bg-base-200"
              >
                <span class="relative inline-flex">
                  <Bulle.avatar user={m} badge={@badges[m.id]} />
                  <span
                    :if={MapSet.member?(@panel.en_ligne, m.id)}
                    class="absolute size-3 rounded-full border-2 border-base-100 bg-success"
                    style="right: -2px; bottom: -2px; top: auto; left: auto;"
                    aria-hidden="true"
                  >
                  </span>
                </span>
                <span :if={User.admin?(m)} class="badge badge-sm badge-ghost">
                  {gettext("admin")}
                </span>
                <span
                  :if={!User.admin?(m) and MapSet.member?(@moderateurs, m.id)}
                  class="badge badge-sm badge-ghost"
                >
                  {gettext("modérateur")}
                </span>
                <span>{m.name}</span>
                <span
                  :if={MapSet.member?(@panel.en_ligne, m.id) and m.id != @current_user.id}
                  class="text-xs text-success"
                >
                  {gettext("en ligne")}
                </span>
                <span :if={m.id == @current_user.id} class="text-xs text-base-content/60">
                  {gettext("(vous)")}
                </span>
              </button>
            </li>
          </ul>
        </section>

        <section class="mt-6">
          <h3 class="text-sm font-semibold">{gettext("Galerie")}</h3>
          <p :if={@panel.images == []} class="mt-2 text-sm text-base-content/75">
            {gettext("Aucune image pour l'instant.")}
          </p>
          <div :if={@panel.images != []} class="mt-2 grid grid-cols-3 gap-1.5">
            <button
              :for={a <- @panel.images}
              type="button"
              data-lightbox="galerie"
              data-src={~p"/pieces/#{a.id}"}
              data-alt={a.filename}
              class="aspect-square overflow-hidden rounded-field"
              aria-label={gettext("Agrandir l'image %{filename}", filename: a.filename)}
            >
              <img src={~p"/pieces/#{a.id}"} alt="" loading="lazy" class="h-full w-full object-cover" />
            </button>
          </div>
        </section>
      </aside>
    </div>
    """
  end

  # La description se réécrit ici par l'équipe ou un modérateur du salon
  # (D016, D037), jamais quand l'hôte la tient (D037).
  defp description_modifiable?(room, user, moderateur),
    do: (User.admin?(user) or moderateur) and not Room.description_by_host?(room)

  attr :cle, :string, required: true
  attr :titre, :string, required: true
  attr :ouverte, :boolean, required: true
  attr :rooms, :list, required: true

  # The heading of a list. Closed, it still says what is new inside, so a
  # private message is not missed behind the rooms (D030).
  defp entete_liste(assigns) do
    assigns =
      assigns
      |> assign(:non_lus, Enum.sum_by(assigns.rooms, & &1.unread_count))
      |> assign(:nomme, Enum.any?(assigns.rooms, &(&1.mention_count > 0)))

    ~H"""
    <button
      type="button"
      phx-click="liste"
      phx-value-liste={@cle}
      aria-expanded={to_string(@ouverte)}
      aria-controls={"liste-" <> @cle}
      class="entete-liste mt-2 flex w-full cursor-pointer items-center gap-2 rounded-field px-3 py-2 text-left text-xs font-semibold uppercase tracking-wide text-base-content/70 hover:bg-base-100"
    >
      <.icon
        name="hero-chevron-right"
        class={["size-3.5 transition-transform duration-150", @ouverte && "rotate-90"]}
      />
      <span class="flex-1">{@titre}</span>
      <span
        :if={!@ouverte and @nomme}
        class="rounded-full border border-primary px-1.5 py-0.5 text-xs font-semibold normal-case text-primary"
        title={gettext("On vous y nomme")}
      >
        @
      </span>
      <span
        :if={!@ouverte and @non_lus > 0}
        class="rounded-full bg-primary px-1.5 py-0.5 text-xs font-semibold tabular-nums text-primary-content"
        aria-label={ngettext("%{count} nouveaux messages", "%{count} nouveaux messages", @non_lus)}
      >
        {@non_lus}
      </span>
    </button>
    """
  end

  attr :r, :map, required: true
  attr :room, :map, default: nil
  attr :pw, :boolean, default: false

  # A row of the list: a room, or a private conversation under the other
  # person's name and photo (D030).
  defp lien_salon(assigns) do
    ~H"""
    <.link
      patch={~p"/salons/#{@r.id}"}
      aria-current={@room && @room.id == @r.id && "page"}
      class={[
        "salon flex items-center gap-2 rounded-field px-3 py-3 sm:py-2 text-[15px] sm:text-sm",
        @room && @room.id == @r.id && "bg-base-100 border border-base-300 font-semibold",
        !(@room && @room.id == @r.id) && "border border-transparent hover:bg-base-100",
        @r.unread && "font-semibold text-secondary"
      ]}
    >
      <span :if={!@r.interlocuteur} aria-hidden="true" class="text-base-content/50">#</span>
      <span :if={@r.interlocuteur} aria-hidden="true" class="inline-flex">
        <Bulle.avatar user={@r.interlocuteur} taille={:mini} />
      </span>
      <span class="min-w-0 flex-1 truncate">{@r.name}</span>
      <span :if={@r.idle_since} class="text-xs font-normal text-base-content/60">
        {gettext("en veille")}
      </span>
      <span
        :if={@r.mention_count > 0}
        class="rounded-full border border-primary px-1.5 py-0.5 text-xs font-semibold text-primary"
        title={gettext("On vous y nomme")}
        aria-label={
          ngettext("%{count} message vous nomme", "%{count} messages vous nomment", @r.mention_count)
        }
      >
        @
      </span>
      <span
        :if={@r.unread_count > 0}
        class="non-lus rounded-full bg-primary px-1.5 py-0.5 text-xs font-semibold tabular-nums text-primary-content"
        aria-label={
          ngettext("%{count} nouveaux messages", "%{count} nouveaux messages", @r.unread_count)
        }
      >
        {if @pw and @r.unread_count > 99, do: "99+", else: @r.unread_count}
      </span>
    </.link>
    """
  end

  # A member's card. The country is named in the reader's browser language
  # (data-pays, salon.js): no list of countries to keep on the server.
  attr :member, :map, required: true
  attr :badge, :atom, default: nil
  attr :dm, :map, default: nil
  attr :current_user, :map, default: nil

  def fiche(assigns) do
    ~H"""
    <div
      class="fixed inset-0 z-40 flex items-center justify-center bg-black/20 p-4"
      phx-window-keydown="close-profile"
      phx-key="Escape"
    >
      <div
        class="w-full max-w-xs rounded-box border border-base-300 bg-base-100 p-5 text-center"
        phx-click-away="close-profile"
        role="dialog"
        aria-label={gettext("Fiche de %{name}", name: @member.name)}
      >
        <div class="flex justify-center">
          <Bulle.avatar user={@member} badge={@badge} taille={:grand} />
        </div>
        <p :if={@badge && @badge != :equipe} class="mt-3 text-xs text-base-content/70">
          {Kora.Badges.label(@badge)}
        </p>
        <p :if={Bulle.statut(@member)} class="mt-3 text-xs text-base-content/70">
          {@member.host_badge_label}
        </p>
        <p class="mt-2 font-heading text-lg font-semibold">{@member.name}</p>
        <p :if={User.admin?(@member)} class="text-xs text-base-content/70">
          {Kora.Emails.wording(:admin_label)}
        </p>
        <p :if={@member.properties_count} class="mt-2 text-sm text-base-content/85">
          {ngettext("%{count} bien déclaré", "%{count} biens déclarés", @member.properties_count)}
        </p>
        <p :if={@member.bio} class="mt-3 whitespace-pre-line text-sm text-base-content/85">
          {@member.bio}
        </p>
        <p :if={@member.country} class="mt-3 text-sm">
          <span aria-hidden="true">{Bulle.flag(@member.country)}</span>
          <span id={"pays-#{@member.id}"} phx-hook="NomPays" data-pays={@member.country}>
            {@member.country}
          </span>
        </p>
        <p class="mt-1 text-xs text-base-content/60">
          {gettext("Membre depuis %{date}", date: Fil.month_year(@member.inserted_at))}
        </p>
        <%!-- Écrire en privé, et bloquer (D030). L'équipe ne se bloque pas. --%>
        <div
          :if={@dm && @current_user && @member.id != @current_user.id}
          class="mt-4 flex flex-col gap-2"
        >
          <button
            :if={@dm.ecrire == :ok}
            type="button"
            phx-click="ecrire"
            phx-value-id={@member.id}
            class="btn btn-primary btn-sm"
          >
            <.icon name="hero-chat-bubble-left-right" class="size-4" /> {gettext(
              "Écrire un message privé"
            )}
          </button>
          <p :if={@dm.ecrire != :ok} class="text-xs text-base-content/70">
            {refus_texte(elem(@dm.ecrire, 1))}
          </p>
          <button
            :if={@dm.bloquable and not @dm.bloque}
            type="button"
            phx-click="bloquer"
            phx-value-id={@member.id}
            class="btn btn-ghost btn-xs text-base-content/70"
          >
            {gettext("Ne plus recevoir ses messages privés")}
          </button>
          <button
            :if={@dm.bloquable and @dm.bloque}
            type="button"
            phx-click="debloquer"
            phx-value-id={@member.id}
            class="btn btn-ghost btn-xs text-base-content/70"
          >
            {gettext("Recevoir à nouveau ses messages privés")}
          </button>
        </div>
        <button type="button" phx-click="close-profile" class="btn btn-ghost btn-sm mt-3">
          {gettext("Fermer")}
        </button>
      </div>
    </div>
    """
  end

  # Deleting is confirmed here, in the club's own words (D018).
  defp confirmation(assigns) do
    ~H"""
    <div
      class="fixed inset-0 z-50 flex items-center justify-center bg-black/30 p-4"
      phx-window-keydown="cancel-delete"
      phx-key="Escape"
    >
      <div
        class="w-full max-w-sm rounded-box border border-base-300 bg-base-100 p-5"
        role="alertdialog"
        aria-labelledby="titre-suppression"
        phx-click-away="cancel-delete"
      >
        <h2 id="titre-suppression" class="font-heading text-lg font-semibold">
          {gettext("Supprimer ce message ?")}
        </h2>
        <p class="mt-1 text-sm text-base-content/80">
          {gettext("Il disparaîtra pour tout le monde, et ne pourra pas revenir.")}
        </p>
        <div class="mt-5 flex justify-end gap-2">
          <button type="button" phx-click="cancel-delete" class="btn btn-ghost btn-sm">
            {gettext("Annuler")}
          </button>
          <button type="button" phx-click="confirm-delete" class="btn btn-error btn-sm">
            {gettext("Supprimer")}
          </button>
        </div>
      </div>
    </div>
    """
  end

  @doc """
  « Salon Feedbacks » en tête du salon (D026). Un salon dont le nom dit déjà
  « Salon » n'en prend pas un second.
  """
  def titre_salon(nom) do
    mot = Kora.Wording.room()

    if String.starts_with?(String.downcase(nom), mot),
      do: nom,
      else: Kora.Wording.room_title() <> " " <> nom
  end
end
