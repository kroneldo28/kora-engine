defmodule KoraWeb.RoomLive.Bulle do
  @moduledoc """
  A message as a bubble (D012): the reader's own on the right, the others on
  the left with an avatar; consecutive messages of one author grouped under a
  single name; reactions, reply quote, edit and « handled » marks.
  """
  use KoraWeb, :html

  alias Kora.Accounts.User
  alias Kora.Badges
  alias Kora.Messaging
  alias Kora.Messaging.Emojis
  alias KoraWeb.RoomLive.Fil

  # Muted colours for initials, readable with white text.
  @palette ~w(#0d3b2e #17795c #4c5c56 #7a6210 #2f5d8a #8a3b5c #5a4a8a #8a5a2f)

  attr :message, :map, required: true
  attr :current_user, :map, required: true
  attr :badges, :map, default: %{}
  # An admin pins a message of a room, never of a private conversation (D030).
  attr :epinglable, :boolean, default: false
  # Un salon archivé (D034) : ni réaction à cliquer, et un menu réduit à la
  # suppression pour l'équipe (modération) ; aucun menu pour les membres.
  attr :lecture_seule, :boolean, default: false
  # Le lecteur modère ce salon (D037), et les modérateurs du salon pour leur badge.
  attr :moderateur, :boolean, default: false
  attr :moderateurs, :any, default: MapSet.new()
  # Lot 7 : the Patrimoware theme lays messages flat, one under the other, the
  # reader's own included — no bubble. Every other theme keeps its bubbles.
  attr :plat, :boolean, default: false

  def bulle(assigns) do
    moderation =
      Messaging.can_moderate?(assigns.current_user, assigns.message, assigns.moderateur)

    assigns =
      assigns
      |> assign(:mine, assigns.message.creator_id == assigns.current_user.id)
      |> assign(:moderation, moderation)
      |> assign(:menu, !assigns.lecture_seule or moderation)

    ~H"""
    <div :if={@message.day_label && !@plat} class="flex justify-center py-2" role="separator">
      <span class="rounded-full border border-base-300 bg-base-100 px-3 py-0.5 text-xs text-base-content/70">
        {@message.day_label}
      </span>
    </div>
    <div :if={@message.day_label && @plat} class="separateur-jour" role="separator">
      <span>{@message.day_label}</span>
    </div>
    <div :if={@message.first_unread && !@plat} class="flex items-center gap-3 py-2" role="separator">
      <span class="h-px flex-1 bg-error/40"></span>
      <span class="text-xs font-semibold text-error">{gettext("Nouveaux messages")}</span>
      <span class="h-px flex-1 bg-error/40"></span>
    </div>
    <div :if={@message.first_unread && @plat} class="separateur-nouveaux" role="separator">
      <span>{gettext("Nouveaux messages")}</span>
    </div>

    <div :if={supprime?(@message)} class="flex justify-center py-1">
      <p class="text-xs italic text-base-content/60">
        {gettext("Message supprimé par %{name}",
          name: (@message.deleted_by && @message.deleted_by.name) || ""
        )}
      </p>
    </div>

    <div
      :if={!supprime?(@message)}
      class={[
        "flex gap-2",
        @mine && !@plat && "justify-end",
        !@message.grouped && "mt-2",
        @plat && "message-plat",
        @plat && !@message.grouped && "message-plat-debut",
        @plat && @mine && "message-moi"
      ]}
    >
      <div :if={!@mine or @plat} class="w-9 shrink-0">
        <button
          :if={!@message.grouped}
          type="button"
          class="cursor-pointer"
          phx-click="profile"
          phx-value-id={@message.creator_id}
          aria-label={gettext("Voir la fiche de %{name}", name: @message.creator.name)}
        >
          <.avatar user={@message.creator} badge={@badges[@message.creator_id]} />
        </button>
      </div>

      <%!-- min-w-0 and max-w-full: a quoted reply is truncated on one line, and
           its min-content width would otherwise size the bubble — wider than a
           phone, overflowing to the left on one's own messages. --%>
      <div class={[
        "relative flex min-w-0 flex-col",
        !@plat && "max-w-[85%] sm:max-w-[70%]",
        @plat && "flex-1",
        @mine && !@plat && "items-end"
      ]}>
        <button
          :if={!@message.grouped && !@mine && !@plat}
          type="button"
          phx-click="profile"
          phx-value-id={@message.creator_id}
          class="mb-0.5 px-1 text-left text-sm font-semibold hover:underline"
        >
          {@message.creator.name}
          <span
            :if={MapSet.member?(@moderateurs, @message.creator_id) and !User.admin?(@message.creator)}
            class="ml-1 text-xs font-normal text-base-content/60"
          >
            {gettext("modérateur")}
          </span>
        </button>
        <%!-- Flat (lot 7): the name, then the time in Plex Mono, on one line. --%>
        <p :if={!@message.grouped && @plat} class="entete-message">
          <button
            type="button"
            phx-click="profile"
            phx-value-id={@message.creator_id}
            class="auteur cursor-pointer hover:underline"
          >
            {@message.creator.name}
          </button>
          <span
            :if={MapSet.member?(@moderateurs, @message.creator_id) and !User.admin?(@message.creator)}
            class="text-xs text-base-content/60"
          >
            {gettext("modérateur")}
          </span>
          <time class="heure" datetime={DateTime.to_iso8601(@message.inserted_at)}>
            {Fil.local_time(@message.inserted_at)}
          </time>
        </p>

        <div class={[
          "min-w-0 max-w-full",
          !@plat && "rounded-2xl border px-3.5 py-2",
          @mine && !@plat && "rounded-br-md border-[#c3dcce] bg-[#e4efe9]",
          !@mine && !@plat && "rounded-bl-md border-base-300 bg-base-100",
          @plat && "corps-plat"
        ]}>
          <button
            :if={@message.reply_to}
            type="button"
            phx-click={JS.dispatch("kora:goto", detail: %{id: "messages-#{@message.reply_to.id}"})}
            class="mb-1.5 block w-full cursor-pointer rounded-lg border border-base-300 bg-base-200/70 px-2.5 py-1.5 text-left text-xs"
          >
            <span class="font-semibold">{@message.reply_to.creator.name}</span>
            <span class="block truncate text-base-content/75">{extrait(@message.reply_to)}</span>
          </button>

          <.corps
            :if={@message.body != ""}
            message={@message}
            current_user={@current_user}
            class="text-[15px] leading-relaxed"
          />

          <div
            :if={@message.attachments != []}
            class={["flex flex-wrap gap-1.5", @message.body != "" && "mt-1.5"]}
          >
            <button
              :for={a <- @message.attachments}
              type="button"
              data-lightbox={"m#{@message.id}"}
              data-src={~p"/pieces/#{a.id}"}
              data-alt={a.filename}
              class="block cursor-pointer overflow-hidden rounded-xl"
              aria-label={gettext("Agrandir l'image %{filename}", filename: a.filename)}
            >
              <img
                src={~p"/pieces/#{a.id}"}
                alt={gettext("Image jointe : %{filename}", filename: a.filename)}
                loading="lazy"
                class={[
                  "object-cover",
                  length(@message.attachments) == 1 && "max-h-72 max-w-full",
                  length(@message.attachments) > 1 && "h-32 w-32 sm:h-36 sm:w-36"
                ]}
              />
            </button>
          </div>

          <p class={[
            "mt-0.5 flex items-center justify-end gap-1.5 text-[11px] text-base-content/55",
            @plat && "pied-message"
          ]}>
            <span :if={@message.edited_at}>{gettext("modifié")}</span>
            <time :if={!@plat} datetime={DateTime.to_iso8601(@message.inserted_at)}>
              {Fil.local_time(@message.inserted_at)}
            </time>
            <button
              :if={@menu}
              type="button"
              data-menu={@message.id}
              aria-haspopup="menu"
              aria-controls={"actions-#{@message.id}"}
              aria-label={gettext("Actions sur ce message")}
              class="-mr-1 cursor-pointer rounded-full px-1.5 text-base leading-none text-base-content/60 hover:bg-base-200 hover:text-base-content"
            >
              ⋯
            </button>
          </p>
        </div>

        <p :if={@message.handled_at} class="mt-1 px-1 text-xs font-medium text-success">
          <span aria-hidden="true">✓</span>
          {if @message.handled_by,
            do: gettext("Traité par %{name}", name: @message.handled_by.name),
            else: gettext("Traité")}
        </p>

        <div
          :if={@message.reactions != []}
          class={["mt-1 flex flex-wrap gap-1", @mine && !@plat && "justify-end", @plat && "reactions"]}
        >
          <button
            :for={{emoji, n, moi, noms} <- reactions(@message, @current_user)}
            type="button"
            disabled={@lecture_seule}
            phx-click={!@lecture_seule && "react"}
            phx-value-id={@message.id}
            phx-value-emoji={emoji}
            title={noms}
            aria-pressed={to_string(moi)}
            aria-label={"#{emoji} #{n}, #{noms}"}
            class={[
              "inline-flex items-center gap-1 rounded-full border px-2 py-0.5 text-sm",
              !@lecture_seule && "cursor-pointer",
              moi && "border-primary/50 bg-primary/10",
              !moi && "border-base-300 bg-base-100",
              !moi && !@lecture_seule && "hover:bg-base-200"
            ]}
          >
            <span>{emoji}</span><span class="text-xs tabular-nums text-base-content/75">{n}</span>
          </button>
        </div>

        <.actions
          :if={@menu}
          message={@message}
          current_user={@current_user}
          mine={@mine}
          epinglable={@epinglable}
          lecture_seule={@lecture_seule}
          moderation={@moderation}
        />
      </div>
    </div>
    """
  end

  attr :message, :map, required: true
  attr :current_user, :map, required: true
  attr :mine, :boolean, required: true
  attr :epinglable, :boolean, default: false
  attr :lecture_seule, :boolean, default: false
  attr :moderation, :boolean, default: false

  # One row, opened by the « ⋯ » next to the time (Ronel, D015), placed by
  # salon.js next to that button, above it when there is no room below.
  defp actions(assigns) do
    ~H"""
    <div
      id={"actions-#{@message.id}"}
      data-actions
      role="menu"
      class="fixed z-30 hidden items-center gap-0.5 whitespace-nowrap rounded-full border border-base-300 bg-base-100 px-1.5 py-1 [&.ouvert]:flex"
    >
      <button
        :for={emoji <- Emojis.quick(Emojis.tone_for(@current_user))}
        :if={!@lecture_seule}
        type="button"
        role="menuitem"
        phx-click="react"
        phx-value-id={@message.id}
        phx-value-emoji={emoji}
        class="cursor-pointer rounded-full px-1.5 py-0.5 text-lg hover:bg-base-200"
        aria-label={gettext("Réagir %{emoji}", emoji: emoji)}
      >
        {emoji}
      </button>
      <.menu_bouton
        :if={!@lecture_seule}
        icon="hero-face-smile"
        label={gettext("Plus de réactions")}
        click={JS.dispatch("kora:pick", detail: %{mode: "react", id: @message.id})}
      />
      <span :if={!@lecture_seule} class="mx-0.5 h-5 w-px bg-base-300" aria-hidden="true"></span>
      <.menu_bouton
        :if={!@lecture_seule}
        icon="hero-arrow-uturn-left"
        label={gettext("Répondre")}
        click="reply"
        id={@message.id}
      />
      <.menu_bouton
        :if={@mine and !@lecture_seule}
        icon="hero-pencil-square"
        label={gettext("Modifier")}
        click="edit"
        id={@message.id}
      />
      <.menu_bouton
        :if={@moderation and !@lecture_seule}
        icon={if @message.handled_at, do: "hero-arrow-path", else: "hero-check-circle"}
        label={if @message.handled_at, do: gettext("Rouvrir"), else: gettext("Marquer traité")}
        click="handled"
        id={@message.id}
      />
      <.menu_bouton
        :if={@epinglable and !@lecture_seule}
        icon="hero-bookmark"
        label={gettext("Épingler en haut du %{room}", room: Kora.Wording.room())}
        click="epingler"
        id={@message.id}
      />
      <.menu_bouton
        :if={@moderation or Messaging.can_delete?(@current_user, @message)}
        icon="hero-trash"
        label={gettext("Supprimer")}
        click="ask-delete"
        id={@message.id}
        danger
      />
    </div>
    """
  end

  attr :icon, :string, required: true
  attr :label, :string, required: true
  attr :click, :any, required: true
  attr :id, :integer, default: nil
  attr :danger, :boolean, default: false

  # An icon with its name for screen readers and a tooltip for the mouse.
  defp menu_bouton(assigns) do
    ~H"""
    <button
      type="button"
      role="menuitem"
      phx-click={@click}
      phx-value-id={@id}
      title={@label}
      aria-label={@label}
      class={[
        "cursor-pointer rounded-full p-1.5",
        @danger && "text-error hover:bg-error/10",
        !@danger && "text-base-content/75 hover:bg-base-200 hover:text-base-content"
      ]}
    >
      <.icon name={@icon} class="size-5" />
    </button>
    """
  end

  attr :message, :map, required: true
  attr :current_user, :map, required: true
  attr :class, :string, default: nil

  @doc """
  The text of a message: formatting (D030), then links, then the « @Nom » of
  the members it mentions (D027). HEEx escapes every part.
  """
  def corps(assigns) do
    ~H"""
    <%!-- phx-no-format: whitespace-pre-wrap would show the template's indentation. --%>
    <p class={["whitespace-pre-wrap break-words", @class]} phx-no-format><%= for {style, bout} <- KoraWeb.Text.split_format(KoraWeb.Text.puces(@message.body)) do %><%= case style do %><% :gras -> %><strong class="font-semibold"><.liens texte={bout} message={@message} current_user={@current_user} /></strong><% :italique -> %><em><.liens texte={bout} message={@message} current_user={@current_user} /></em><% :barre -> %><s><.liens texte={bout} message={@message} current_user={@current_user} /></s><% :code -> %><code class="rounded bg-base-200 px-1 font-mono text-[0.9em]">{bout}</code><% :text -> %><.liens texte={bout} message={@message} current_user={@current_user} /><% end %><% end %></p>
    """
  end

  attr :texte, :string, required: true
  attr :message, :map, required: true
  attr :current_user, :map, required: true

  defp liens(assigns) do
    ~H"""
    <span phx-no-format><%= for part <- KoraWeb.Text.split_links(@texte) do %><%= case part do %><% {:link, url} -> %><a href={url} target="_blank" rel="noopener nofollow ugc" class="underline break-all">{url}</a><% {:text, t} -> %><%= for bout <- KoraWeb.Text.split_mentions(t, noms_mentionnes(@message)) do %><%= case bout do %><% {:mention, nom} -> %><button type="button" phx-click="profile" phx-value-id={id_mentionne(@message, nom)} class={["cursor-pointer rounded px-0.5 font-semibold text-primary hover:underline", id_mentionne(@message, nom) == @current_user.id && "bg-primary/15"]}>@{nom}</button><% {:text, x} -> %>{x}<% end %><% end %><% end %><% end %></span>
    """
  end

  attr :user, :map, required: true
  attr :badge, :atom, default: nil
  # « grand » dans la fiche d'un membre (D026) : la photo doit s'y reconnaître ;
  # « mini » dans la liste des conversations (28 px).
  attr :taille, :atom, default: :petit, values: [:mini, :petit, :grand]

  @doc """
  La photo ou les initiales, entourées de l'anneau du badge (D020) : or,
  argent, bronze pour la semaine passée, vert pour l'équipe. L'anneau porte
  toujours son intitulé, car une couleur seule ne dit rien.

  En bas, au centre, la pastille de statut que donne l'hôte (D039). Son texte
  et celui de l'anneau sont dans une même infobulle (D040), alignée sur le
  bord gauche de la photo pour n'être jamais coupée par le panneau, et dans
  le nom accessible de la photo ; jamais d'attribut `title`.

  Sans photo, l'initiale dessinée par l'hôte (D040, `host_monogram`) : sa
  lettre, ses couleurs et sa trame, dans la police des titres ; sinon les
  initiales du nom.
  """
  def avatar(assigns) do
    statut = statut(assigns.user)

    assigns =
      assigns
      |> assign(:statut, statut)
      |> assign(:infobulle, infobulle(statut, assigns.badge))
      |> assign(:nom_accessible, nom_accessible(assigns.user, statut, assigns.badge))
      |> assign(:monogramme, monogramme(assigns.user))

    ~H"""
    <span
      class={[
        "group/avatar relative inline-flex shrink-0 items-center justify-center rounded-full",
        case @taille do
          :grand -> "size-40"
          :mini -> "size-7"
          :petit -> "size-9"
        end
      ]}
      style={
        @badge &&
          "box-shadow: 0 0 0 #{if @taille == :grand, do: 4, else: 2}px #{Badges.color(@badge)}; padding: #{if @taille == :grand, do: 4, else: 2}px"
      }
      role={@nom_accessible && "img"}
      aria-label={@nom_accessible}
    >
      <img
        :if={@user.avatar_key}
        src={~p"/avatars/#{@user.id}?v=#{@user.avatar_version}"}
        alt=""
        class="size-full rounded-full object-cover"
      />
      <span
        :if={!@user.avatar_key}
        data-monogramme={@monogramme.hote && "hote"}
        class={[
          "inline-flex size-full items-center justify-center rounded-full",
          if(@monogramme.hote, do: "font-heading font-normal", else: "font-semibold"),
          case @taille do
            :grand -> "text-4xl"
            :mini -> "text-xs"
            :petit -> if(@monogramme.hote, do: "text-sm", else: "text-xs")
          end
        ]}
        style={@monogramme.style}
        aria-hidden="true"
      >
        {@monogramme.lettres}
      </span>
      <.pastille :if={@statut} statut={@statut} taille={@taille} />
      <span
        :if={@infobulle != []}
        data-infobulle
        class={[
          "pointer-events-none invisible absolute left-0 top-full z-20 mt-2 w-max max-w-48",
          "rounded-field bg-base-content px-2 py-1 text-left text-xs font-medium leading-snug",
          "whitespace-normal break-words text-base-100 opacity-0 shadow-sm",
          "transition-opacity duration-150 group-hover/avatar:visible group-hover/avatar:opacity-100",
          "in-focus-visible:visible in-focus-visible:opacity-100"
        ]}
        aria-hidden="true"
      >
        <span :for={ligne <- @infobulle} class="block">{ligne}</span>
      </span>
    </span>
    """
  end

  # Ce que dit l'infobulle de la photo (D039, D040) : la pastille de l'hôte,
  # puis l'anneau de contribution (D020).
  defp infobulle(statut, badge),
    do: Enum.reject([statut && statut.label, Badges.label(badge)], &is_nil/1)

  @doc """
  Ce que montre une photo absente (D040) : la lettre de l'hôte, ses couleurs
  et sa trame s'il en a donné (`host_monogram`, déjà validé à l'entrée) ;
  sinon les initiales du nom, en blanc sur une couleur de la palette. Chaque
  champ manquant reprend celui de Kora.
  """
  def monogramme(%{host_monogram: %{} = m} = user) when map_size(m) > 0 do
    fond = m["bg"] || couleur(user)
    texte = m["fg"] || "#ffffff"

    trame =
      if m["pattern"],
        do:
          "; background-image: url(\"#{m["pattern"]}\"); background-repeat: repeat;" <>
            " background-position: center; background-size: 86%",
        else: ""

    %{
      hote: true,
      lettres: m["letter"] || initiales(user.name),
      style: "background-color: #{fond}; color: #{texte}" <> trame
    }
  end

  def monogramme(user),
    do: %{
      hote: false,
      lettres: initiales(user.name),
      style: "background-color: #{couleur(user)}; color: #ffffff"
    }

  # Couleur Forêt pour qui organise, Brique pour l'ambassadeur ; icône et
  # bordure crème (charte de Kwemou, D039).
  @pastilles %{
    "organizer" => %{fond: "#3d472b", icone: :calendrier},
    "ambassador" => %{fond: "#8c491a", icone: :medaille}
  }
  @creme "#f5ead8"

  @doc "La pastille de statut d'un membre, `nil` s'il n'en a pas (D039)."
  def statut(%{host_badge_kind: kind, host_badge_label: label})
      when is_map_key(@pastilles, kind) and is_binary(label) and label != "",
      do: Map.put(@pastilles[kind], :label, label)

  def statut(_user), do: nil

  defp nom_accessible(_user, nil, nil), do: nil

  defp nom_accessible(user, statut, badge),
    do: Enum.join([user.name | infobulle(statut, badge)], " — ")

  attr :statut, :map, required: true
  attr :taille, :atom, required: true

  # Sous 32 px, un simple point : une icône n'y serait plus lisible.
  defp pastille(assigns) do
    ~H"""
    <span
      data-pastille={@statut.icone}
      class={[
        "absolute left-1/2 z-10 inline-flex -translate-x-1/2 items-center justify-center rounded-full",
        case @taille do
          :grand -> "-bottom-2 size-10 border-[3px]"
          :petit -> "-bottom-1 size-4 border-2"
          :mini -> "-bottom-0.5 size-2.5 border-2"
        end
      ]}
      style={"background-color: #{@statut.fond}; border-color: #{creme()}; color: #{creme()}"}
      aria-hidden="true"
    >
      <svg
        :if={@taille != :mini}
        xmlns="http://www.w3.org/2000/svg"
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        stroke-width="2.75"
        stroke-linecap="round"
        stroke-linejoin="round"
        class={if @taille == :grand, do: "size-6", else: "size-2.5"}
      >
        <%= if @statut.icone == :calendrier do %>
          <path d="M8 2v4" /><path d="M16 2v4" />
          <rect width="18" height="18" x="3" y="4" rx="2" /><path d="M3 10h18" />
        <% else %>
          <path d="m15.477 12.89 1.515 8.526a.5.5 0 0 1-.81.47l-3.58-2.687a1 1 0 0 0-1.197 0l-3.586 2.686a.5.5 0 0 1-.81-.469l1.514-8.526" />
          <circle cx="12" cy="8" r="6" />
        <% end %>
      </svg>
    </span>
    """
  end

  defp creme, do: @creme

  @doc """
  Les noms que le message mentionne (D027), pour les surligner : le nom
  complet de chaque membre nommé, et son nom court (D042) s'il n'est qu'à lui
  parmi eux.
  """
  def noms_mentionnes(message), do: message |> nommes_par_nom() |> Map.keys()

  @doc "L'identifiant du membre nommé, pour ouvrir sa fiche d'un clic (D027)."
  def id_mentionne(message, nom), do: message |> nommes_par_nom() |> Map.get(nom)

  defp nommes_par_nom(%{mentions: mentions}) when is_list(mentions) do
    membres = mentions |> Enum.map(& &1.user) |> Enum.uniq_by(& &1.id)
    courts = Kora.Messaging.noms_de_mention(membres)

    Enum.reduce(membres, %{}, fn membre, noms ->
      noms |> Map.put_new(membre.name, membre.id) |> Map.put_new(courts[membre.id], membre.id)
    end)
  end

  defp nommes_par_nom(_message), do: %{}

  @doc "Un message retiré par un administrateur : il reste une ligne, pas le texte (D020)."
  def supprime?(message), do: not message.active

  @doc "Reactions of a message grouped by emoji, in the order they first appeared."
  def reactions(message, user) do
    message.reactions
    |> Enum.sort_by(& &1.inserted_at, DateTime)
    |> Enum.group_by(& &1.emoji)
    |> Enum.map(fn {emoji, rs} ->
      {emoji, length(rs), Enum.any?(rs, &(&1.user_id == user.id)),
       Enum.map_join(rs, ", ", & &1.user.name), hd(rs).inserted_at}
    end)
    |> Enum.sort_by(&elem(&1, 4), DateTime)
    |> Enum.map(fn {e, n, moi, noms, _} -> {e, n, moi, noms} end)
  end

  @doc "A short line for a quoted message."
  def extrait(message) do
    case {String.trim(message.body || ""), message.attachments} do
      {"", [_]} -> "📷 " <> gettext("Image")
      {"", [_ | _] = a} -> "📷 " <> ngettext("%{count} image", "%{count} images", length(a))
      {body, _} -> body |> KoraWeb.Text.sans_marques() |> String.slice(0, 140)
    end
  end

  @doc """
  Les initiales d'un nom (D040) : la première lettre de ses deux premiers mots,
  jamais un signe. Un mot sans lettre — le « · » de « Awa · Famille
  Kouakep » — clôt le nom : ce qui suit le complète, ce n'est plus lui.
  """
  def initiales(name) when is_binary(name) do
    mots = String.split(name, ~r/\s+/u, trim: true)

    # Un nom qui commence par un signe : ses premiers mots qui ont une lettre.
    retenus =
      case Enum.take_while(mots, &lettre?/1) do
        [] -> Enum.filter(mots, &lettre?/1)
        debut -> debut
      end

    retenus
    |> Enum.take(2)
    |> Enum.map_join(&premiere_lettre/1)
    |> String.upcase()
  end

  def initiales(_), do: ""

  defp lettre?(mot), do: mot =~ ~r/\p{L}/u

  defp premiere_lettre(mot),
    do: Enum.find(String.graphemes(mot), "", &(&1 =~ ~r/^\p{L}/u))

  defp couleur(user), do: Enum.at(@palette, rem(user.id, length(@palette)))

  @doc "The flag emoji of an ISO country code: two regional indicator letters."
  def flag(<<a, b>>) when a in ?A..?Z and b in ?A..?Z,
    do: <<0x1F1E6 + a - ?A::utf8, 0x1F1E6 + b - ?A::utf8>>

  def flag(_), do: nil
end
