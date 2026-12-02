defmodule KoraWeb.RoomLive.Vues do
  @moduledoc """
  Members, statistics and settings, shown where the messages are (D018): the
  list of rooms stays on the side, nothing opens another page.
  """
  use KoraWeb, :html

  alias Kora.Accounts.User
  alias Kora.Messaging.Emojis
  alias KoraWeb.RoomLive.{Bulle, Fil}

  attr :rooms, :list, required: true
  attr :archived, :list, default: []
  attr :admin, :boolean, default: false

  @doc """
  « En veille » (D020, D035) : d'abord les salons archivés du membre — on les
  relit, on n'y écrit plus — puis, pour les administrateurs, les salons qui
  n'ont plus personne pour les justifier. Les deux quittent la liste des salons.
  """
  def veille(assigns) do
    ~H"""
    <p class="text-sm text-base-content/75">
      {gettext("Archivés : vous pouvez relire les messages, mais plus en écrire.")}
    </p>
    <p :if={@archived == []} class="mt-4 text-sm text-base-content/70">
      {gettext("Aucun %{room} archivé.", room: Kora.Wording.room())}
    </p>
    <ul
      :if={@archived != []}
      class="mt-4 divide-y divide-base-300 rounded-box border border-base-300 bg-base-100"
    >
      <li :for={r <- @archived}>
        <.link
          navigate={~p"/salons/#{r.id}"}
          class="flex cursor-pointer items-center gap-3 px-4 py-3 hover:bg-base-200"
        >
          <span aria-hidden="true" class="text-base-content/50">#</span>
          <span class="min-w-0 flex-1">
            <span class="block truncate font-semibold">{r.name}</span>
            <span class="block text-xs text-base-content/70">
              {gettext("Archivé le %{date}", date: Fil.numeric_date(Fil.local_date(r.archived_at)))}
            </span>
          </span>
        </.link>
      </li>
    </ul>
    <div :if={@admin} class="mt-8">
      <h2 class="font-heading font-semibold">{gettext("Sans membre")}</h2>
      <p class="mt-1 text-sm text-base-content/75">
        {gettext("Ces %{rooms} n'ont plus aucun membre qui les justifie.",
          rooms: Kora.Wording.rooms()
        )}
        {gettext(
          "Ils restent lisibles pour l'équipe, et se réveillent seuls dès que quelqu'un y revient."
        )}
      </p>
      <p :if={@rooms == []} class="mt-4 text-sm text-base-content/70">
        {gettext("Aucun %{room} en veille.", room: Kora.Wording.room())}
      </p>
      <ul
        :if={@rooms != []}
        class="mt-4 divide-y divide-base-300 rounded-box border border-base-300 bg-base-100"
      >
        <li :for={r <- @rooms}>
          <.link
            navigate={~p"/salons/#{r.id}"}
            class="flex cursor-pointer items-center gap-3 px-4 py-3 hover:bg-base-200"
          >
            <span aria-hidden="true" class="text-base-content/50">#</span>
            <span class="min-w-0 flex-1">
              <span class="block truncate font-semibold">{r.name}</span>
              <span class="block text-xs text-base-content/70">
                {gettext("En veille depuis %{date}",
                  date: Fil.numeric_date(Fil.local_date(r.idle_since))
                )} · {ngettext("%{count} message", "%{count} messages", r.messages_count)}
              </span>
            </span>
          </.link>
        </li>
      </ul>
    </div>
    """
  end

  attr :members, :list, required: true
  attr :badges, :map, default: %{}
  # Lot 7 : in the Patrimoware theme, the members as cards, two columns from 1024 px.
  attr :pw, :boolean, default: false

  def membres(assigns) do
    ~H"""
    <p class="text-sm text-base-content/75">
      <%!-- Lot 8 (écart 20): the list counts the team, the statistics do not; in the
           Patrimoware theme each page says what it counts. --%>
      <%= if @pw do %>
        {ngettext(
          "%{count} membre, équipe comprise.",
          "%{count} membres, équipe comprise.",
          length(@members)
        )}
      <% else %>
        {ngettext("%{count} membre.", "%{count} membres.", length(@members))}
      <% end %>
      {gettext("Réservé aux administrateurs.")}
      {gettext("Un compte %{host} apparaît ici à sa première visite %{of_the_place}.",
        host: KoraWeb.Layouts.host_name(),
        of_the_place: Kora.Emails.wording(:of_the_place)
      )}
    </p>
    <ul class={[
      "mt-4",
      !@pw && "divide-y divide-base-300 rounded-box border border-base-300 bg-base-100",
      @pw && "cartes-membres"
    ]}>
      <li :for={m <- @members}>
        <button
          type="button"
          phx-click="profile"
          phx-value-id={m.user.id}
          class="flex w-full cursor-pointer items-center gap-3 px-4 py-3 text-left hover:bg-base-200"
        >
          <Bulle.avatar user={m.user} badge={@badges[m.user.id]} />
          <span class="min-w-0 flex-1">
            <span class="block truncate font-semibold">
              {m.user.name}
              <span :if={User.admin?(m.user)} class="text-xs font-normal text-base-content/60">
                · {gettext("admin")}
              </span>
            </span>
            <span class="block text-xs text-base-content/70">
              {gettext("Membre depuis %{date}", date: Fil.month_year(m.user.inserted_at))}
              <span :if={m.user.last_authenticated_at}>
                · {gettext("venu %{day}",
                  day:
                    Fil.day_label(
                      Fil.local_date(m.user.last_authenticated_at),
                      Fil.local_date(DateTime.utc_now())
                    )
                    |> String.downcase()
                )}
              </span>
            </span>
          </span>
          <span class="shrink-0 text-right text-xs tabular-nums text-base-content/70">
            {ngettext("%{count} message", "%{count} messages", m.messages)}
          </span>
        </button>
      </li>
    </ul>
    """
  end

  attr :overview, :map, required: true
  attr :rooms, :list, required: true
  # Lot 7 : key figures, bars and their bubble in the Patrimoware theme.
  attr :pw, :boolean, default: false

  def statistiques(assigns) do
    assigns =
      assign(
        assigns,
        :max_day,
        assigns.overview.per_day |> Enum.map(&elem(&1, 1)) |> Enum.max(fn -> 0 end) |> max(1)
      )
      |> assign(
        :max_writer,
        assigns.overview.top_writers |> Enum.map(&elem(&1, 1)) |> Enum.max(fn -> 0 end) |> max(1)
      )

    ~H"""
    <p class="text-sm text-base-content/75">
      {gettext("Réservé aux administrateurs.")}
      {gettext("Aucune donnée patrimoniale : des messages, des salons, des présences.")}
    </p>
    <dl class={["mt-4 grid grid-cols-2 gap-2 lg:grid-cols-3", @pw && "chiffres-cles"]}>
      <.chiffre
        label={if @pw, do: gettext("Membres, hors équipe"), else: gettext("Membres")}
        value={@overview.members}
      />
      <.chiffre label={gettext("Venus cette semaine")} value={@overview.came_this_week} />
      <.chiffre label={gettext("Messages, 7 jours")} value={@overview.messages_week} />
      <.chiffre label={gettext("Messages, 30 jours")} value={@overview.messages_month} />
      <.chiffre label={gettext("Réactions, 30 jours")} value={@overview.reactions_month} />
      <.chiffre label={gettext("Images, 30 jours")} value={@overview.images_month} />
    </dl>

    <section class={["mt-5 rounded-box border border-base-300 bg-base-100 p-4", @pw && "carte-stats"]}>
      <h3 class="text-sm font-semibold">{gettext("Messages par jour, 30 derniers jours")}</h3>
      <div
        class={["mt-3 flex h-24 items-end gap-0.5", @pw && "barres-jours"]}
        role="img"
        aria-label={gettext("Messages par jour sur 30 jours")}
      >
        <div
          :for={{day, n} <- @overview.per_day}
          class="flex-1 rounded-t-sm bg-primary/70"
          style={"height: #{max(2, round(n / @max_day * 100))}%"}
          title={!@pw && gettext("%{day} : %{n}", day: Fil.numeric_day(day), n: n)}
          data-bulle={@pw && gettext("%{day} : %{n}", day: Fil.numeric_day(day), n: n)}
        >
        </div>
      </div>
    </section>

    <section
      :if={@overview.top_writers != []}
      class={["mt-5 rounded-box border border-base-300 bg-base-100 p-4", @pw && "carte-stats"]}
    >
      <h3 class="text-sm font-semibold">{gettext("Les plus actifs, 30 jours")}</h3>
      <ol class={["mt-2 divide-y divide-base-300 text-sm", @pw && "plus-actifs"]}>
        <li :for={{name, n} <- @overview.top_writers} class="flex justify-between py-1.5">
          <span>{name}</span>
          <span
            :if={@pw}
            class="barre-actif"
            aria-hidden="true"
            style={"--part: #{round(n / @max_writer * 100)}%"}
          >
          </span>
          <span class="tabular-nums text-base-content/75">{n}</span>
        </li>
      </ol>
    </section>

    <section class="mt-5 rounded-box border border-base-300 bg-base-100 p-4">
      <h3 class="text-sm font-semibold">{Kora.Wording.rooms_title()}</h3>
      <p class="mt-1 text-xs text-base-content/70">
        {gettext("Créés automatiquement à partir des comptes %{host}.",
          host: KoraWeb.Layouts.host_name()
        )}
        {depart_d_un_salon()}
      </p>
      <div class="mt-3 divide-y divide-base-300">
        <details :for={r <- @rooms} class="py-2">
          <summary class="flex cursor-pointer flex-wrap items-baseline gap-x-3 gap-y-0.5 text-sm">
            <span class="font-semibold">{r.room.name}</span>
            <span class="text-xs text-base-content/60">
              {case r.room.type do
                "open" -> gettext("tout le monde")
                "team" -> gettext("équipe, jusqu'au lancement")
                _ -> gettext("calculé")
              end}{if r.room.admins_only,
                do: " · " <> gettext("équipe seule")}
            </span>
            <span :if={r.room.idle_since} class="text-xs font-semibold text-warning">
              {gettext("en veille")}
            </span>
            <span class="ml-auto text-xs tabular-nums text-base-content/70">
              {ngettext(
                "%{count} membre hors équipe",
                "%{count} membres hors équipe",
                length(r.members)
              )} · {ngettext("%{count} message", "%{count} messages", r.room.messages_count)}
            </span>
          </summary>
          <div class="mt-2 pl-3 text-xs text-base-content/75">
            <p>
              {gettext("Créé le %{date} · dernière activité %{last}",
                date: Fil.numeric_date(Fil.local_date(r.room.inserted_at)),
                last:
                  if(r.last_at,
                    do: Fil.day_label(Fil.local_date(r.last_at), Fil.local_date(DateTime.utc_now())),
                    else: gettext("aucune")
                  )
              )}
            </p>
            <ul class="mt-1 columns-2 sm:columns-3">
              <li :for={m <- r.members}>
                {m.name}<span :if={m.leaving_at} class="text-warning"> · {gettext("part le %{date}", date: Fil.numeric_day(Fil.local_date(m.leaving_at)))}</span>
              </li>
            </ul>
          </div>
        </details>
      </div>
    </section>
    """
  end

  attr :form, :any, required: true
  attr :current_user, :map, required: true
  attr :saved, :boolean, default: false

  def reglages(assigns) do
    ~H"""
    <div class="max-w-lg">
      <div
        :if={@saved}
        role="status"
        class="mb-4 rounded-field border border-success/30 bg-success/10 px-3.5 py-3 text-sm"
      >
        {gettext("C'est enregistré.")}
      </div>
      <p :if={@current_user.external_id} class="text-sm text-base-content/80">
        {gettext("Les autres vous voient sous le nom de")} <strong>{@current_user.name}</strong>. {gettext(
          "Votre nom, votre photo et votre présentation se changent dans les paramètres de %{host}.",
          host: Layouts.host_name()
        )}
      </p>
      <.form
        for={@form}
        id="reglages"
        phx-change="reglages-validate"
        phx-submit="reglages-save"
        class="mt-4 flex flex-col gap-4"
      >
        <.input
          :if={is_nil(@current_user.external_id)}
          field={@form[:name]}
          type="text"
          label={gettext("Votre prénom, tel que les autres le voient")}
        />
        <.input
          field={@form[:notify_by_email]}
          type="checkbox"
          label={
            gettext(
              "Recevoir un e-mail quand on me répond, et au plus un récapitulatif par jour des %{rooms} où il y a du nouveau",
              rooms: Kora.Wording.rooms()
            )
          }
        />
        <%!-- D030 : l'équipe, elle, peut toujours vous écrire. --%>
        <.input
          :if={!User.admin?(@current_user)}
          field={@form[:accepts_direct_messages]}
          type="checkbox"
          label={
            gettext("Recevoir des messages privés des autres membres.") <>
              " " <>
              gettext("Décoché, seule l'équipe %{of_the_place} peut vous écrire en privé.",
                of_the_place: Kora.Emails.wording(:of_the_place)
              )
          }
        />
        <.teint :if={Emojis.tone_choice?()} form={@form} />
        <button type="submit" class="btn btn-primary self-start">{gettext("Enregistrer")}</button>
      </.form>
      <.link
        :if={is_nil(@current_user.external_id)}
        href={~p"/sortir"}
        method="delete"
        class="mt-6 inline-block text-sm underline"
      >
        {gettext("Sortir sur cet appareil")}
      </.link>
    </div>
    """
  end

  attr :form, :any, required: true

  # Le teint des émojis de personnes et de mains (D037) : seulement là où
  # l'instance en a un par défaut (`KORA_DEFAULT_SKIN_TONE`), Baraza ; ailleurs
  # rien ne change. Coché : le choix du membre, sinon celui de l'instance.
  defp teint(assigns) do
    assigns =
      assign(assigns, :choisi, Emojis.tone_for(%{skin_tone: assigns.form[:skin_tone].value}))

    ~H"""
    <fieldset id="teint-emojis">
      <legend class="text-sm font-semibold">{gettext("Teint des émojis")}</legend>
      <p class="text-xs text-base-content/70">
        {gettext("Pour les personnes et les mains, dans les réactions et le sélecteur d'émojis.")}
      </p>
      <div class="mt-2 flex flex-wrap gap-2">
        <label
          :for={tone <- Emojis.tones()}
          class={[
            "flex cursor-pointer items-center gap-2 rounded-field border px-3 py-2 text-sm",
            tone == @choisi && "border-primary bg-primary/10",
            tone != @choisi && "border-base-300 hover:bg-base-200"
          ]}
        >
          <input
            type="radio"
            name={@form[:skin_tone].name}
            value={tone}
            checked={tone == @choisi}
            class="radio radio-sm"
          />
          <span class="text-xl" aria-hidden="true">{Emojis.with_tone("👍", tone)}</span>
          <span>{nom_teint(tone)}</span>
        </label>
      </div>
    </fieldset>
    """
  end

  defp nom_teint("none"), do: gettext("Jaune")
  defp nom_teint("medium"), do: gettext("Moyen")
  defp nom_teint("medium_dark"), do: gettext("Moyen foncé")
  defp nom_teint("dark"), do: gettext("Foncé")

  attr :label, :string, required: true
  attr :value, :integer, required: true

  defp chiffre(assigns) do
    ~H"""
    <div class="rounded-box border border-base-300 bg-base-100 px-3 py-3">
      <dt class="text-xs text-base-content/70">{@label}</dt>
      <dd class="font-heading text-2xl font-semibold tabular-nums">{@value}</dd>
    </div>
    """
  end

  # Ce que devient un salon calculé par l'hôte (D015, D031) : le délai de
  # départ est un réglage d'instance — un mois chez Patrimoware, aucun chez
  # Kwemou.
  defp depart_d_un_salon do
    case Application.get_env(:kora, :leaving_grace_days, 30) do
      days when is_integer(days) and days > 0 ->
        ngettext(
          "Un %{room} sans membre passe en veille ; un membre qui n'y a plus sa place le garde %{count} jour, prévenu par e-mail.",
          "Un %{room} sans membre passe en veille ; un membre qui n'y a plus sa place le garde %{count} jours, prévenu par e-mail.",
          days,
          room: Kora.Wording.room()
        )

      _ ->
        gettext(
          "Un %{room} sans membre passe en veille ; un membre qui n'y a plus sa place en sort aussitôt.",
          room: Kora.Wording.room()
        )
    end
  end
end
