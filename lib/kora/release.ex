defmodule Kora.Release do
  @moduledoc """
  Tasks run inside the release, where Mix is absent:

      bin/kora eval "Kora.Release.migrate()"
      bin/kora eval 'Kora.Release.setup("Le Club Patrimoware", "patrimoware", "patrimoware", "pilotes-2026")'
      bin/kora eval 'Kora.Release.add_admin("patrimoware", "prenom@exemple.com", "Prénom")'

  Nothing here prints a secret. The invitation link is shown to administrators
  on the « Inviter » page.
  """
  @app :kora

  alias Kora.{Accounts, Messaging}

  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end
  end

  def rollback(repo, version) do
    load_app()
    {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :down, to: version))
  end

  @default_rooms [
    %{
      name: "Vos retours",
      description: "Ce qui vous a aidé, ce qui vous a gêné, ce qui manque.",
      position: 1
    },
    %{
      name: "Entre pilotes",
      description: "Vos questions, entre membres.",
      position: 2
    }
  ]

  @doc """
  Creates the community and its rooms. Does nothing if it exists.

  `join_code` is the end of the invitation link. Pass one when another
  application links to the invitation (Patrimoware does), otherwise a random
  one is drawn. `rooms` : the open rooms created with the community — Baraza
  (Kwemou, D031) starts with none, every room comes from an event:

      bin/kora eval 'Kora.Release.setup("Baraza", "kwemou", "kwemou", nil, [])'
  """
  def setup(name, slug, theme \\ "light", join_code \\ nil, rooms \\ @default_rooms) do
    start_app()

    case Accounts.get_account_by_slug(slug) do
      nil ->
        {:ok, account} =
          Accounts.create_account(%{
            name: name,
            slug: slug,
            theme: theme,
            join_code: join_code || Accounts.generate_join_code()
          })

        Enum.each(rooms, &({:ok, _} = Messaging.create_room(account, &1)))
        IO.puts("Communauté « #{name} » créée avec #{length(rooms)} salons.")

      _account ->
        IO.puts("La communauté « #{slug} » existe déjà : rien n'a changé.")
    end
  end

  @doc "Adds a member as administrator, or promotes an existing one."
  def add_admin(slug, email, name) do
    start_app()
    account = Accounts.get_account_by_slug(slug) || raise "communauté #{slug} introuvable"
    {:ok, user} = Accounts.join(account, %{"name" => name, "email_address" => email})
    {:ok, _} = Accounts.make_admin(user)
    IO.puts("#{name} est administrateur de « #{account.name} ».")
  end

  defp start_app do
    load_app()
    Application.ensure_all_started(@app)
  end

  defp repos, do: Application.fetch_env!(@app, :ecto_repos)

  defp load_app do
    Application.ensure_loaded(@app)
  end

  @doc """
  Translates a room of the community, found by its name in the default language:

      bin/kora eval 'Kora.Release.translate_room("patrimoware", "Vos retours", "de", "Ihr Feedback", "…")'
  """
  def translate_room(slug, name, locale, translated_name, translated_description \\ nil) do
    start_app()
    import Ecto.Query
    account = Accounts.get_account_by_slug(slug) || raise "communauté #{slug} introuvable"

    room =
      Kora.Repo.one!(
        from r in Kora.Messaging.Room, where: r.account_id == ^account.id and r.name == ^name
      )

    t = %{"name" => translated_name, "description" => translated_description}
    translations = Map.put(room.translations || %{}, locale, t)
    room |> Ecto.Changeset.change(translations: translations) |> Kora.Repo.update!()
    IO.puts("« #{name} » traduit en #{locale}.")
  end

  @doc """
  Crée le salon d'essai et y met l'équipe (D021).

  Les salons calculés naissent à la première entrée de quelqu'un qu'ils
  concernent. Celui-ci doit exister tout de suite, pour que l'équipe puisse y
  faire ses essais sans attendre. Rejouable.
  """
  def salon_essai(slug) do
    start_app()
    import Ecto.Query
    alias Kora.Accounts.User
    alias Kora.Messaging.{Membership, Room}

    account = Accounts.get_account_by_slug(slug) || raise "communauté #{slug} introuvable"
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    room =
      case Kora.Repo.get_by(Room, account_id: account.id, key: "equipe:essai") do
        nil ->
          Kora.Repo.insert!(%Room{
            account_id: account.id,
            key: "equipe:essai",
            type: "managed",
            name: "Salon d'essai",
            description: "Pour les essais de l'équipe. Rien de ce qui s'y dit ne compte.",
            translations: %{"de" => %{"name" => "Testraum"}},
            position: 900
          })

        room ->
          room
      end

    admins =
      Kora.Repo.all(
        from u in User,
          where: u.account_id == ^account.id and u.active and u.role == "administrator",
          select: u.id
      )

    Kora.Repo.insert_all(
      Membership,
      Enum.map(admins, &%{room_id: room.id, user_id: &1, inserted_at: now, updated_at: now}),
      on_conflict: [set: [active: true, updated_at: now]],
      conflict_target: [:room_id, :user_id]
    )

    IO.puts("Salon d'essai ##{room.id} prêt, #{length(admins)} administrateurs dedans.")
  end

  @doc """
  Club v2 for Patrimoware (D015), run once:

      bin/kora eval 'Kora.Release.club_v2("patrimoware")'

  « Vos retours » becomes « Feedbacks »; « Annonces » is created, the team
  alone posts there, everyone is in it; « Entre pilotes » becomes « Pilotes »,
  a room Patrimoware fills from the sign-up code (key `cohorte:pilot`).
  Rerunning it changes nothing more.
  """
  def club_v2(slug) do
    start_app()
    import Ecto.Query
    alias Kora.Messaging.Room
    account = Accounts.get_account_by_slug(slug) || raise "communauté #{slug} introuvable"
    rooms = Kora.Repo.all(from r in Room, where: r.account_id == ^account.id)
    by_name = &Enum.find(rooms, fn r -> r.name == &1 end)

    if room = by_name.("Vos retours") do
      room
      |> Ecto.Changeset.change(
        name: "Feedbacks",
        position: 1,
        translations: %{
          "de" => %{
            "name" => "Feedback",
            "description" => "Was Ihnen geholfen hat, was Sie gestört hat, was fehlt."
          }
        }
      )
      |> Kora.Repo.update!()
    end

    if room = by_name.("Entre pilotes") do
      room
      |> Ecto.Changeset.change(
        name: "Pilotes",
        key: "cohorte:pilot",
        type: "managed",
        position: 5,
        description: "Entre pilotes : vos questions, vos astuces.",
        translations: %{
          "de" => %{
            "name" => "Piloten",
            "description" => "Unter Piloten: Ihre Fragen, Ihre Tipps."
          }
        }
      )
      |> Kora.Repo.update!()
    end

    unless by_name.("Annonces") do
      {:ok, annonces} =
        Messaging.create_room(account, %{
          name: "Annonces",
          position: 0,
          description: "Les annonces de l'équipe et les nouveautés de Patrimoware."
        })

      annonces
      |> Ecto.Changeset.change(
        admins_only: true,
        translations: %{
          "de" => %{
            "name" => "Ankündigungen",
            "description" => "Ankündigungen des Teams und Neuigkeiten von Patrimoware."
          }
        }
      )
      |> Kora.Repo.update!()
    end

    IO.puts("Club v2 en place pour « #{account.name} ».")
  end

  @doc """
  Le message de bienvenue aux membres déjà entrés (D030), une fois : ceux qui
  l'ont reçu ne le reçoivent pas deux fois.

      bin/kora eval 'Kora.Release.souhaiter_bienvenue("patrimoware")'
  """
  def souhaiter_bienvenue(slug) do
    start_app()
    import Ecto.Query
    alias Kora.Accounts.{Account, User}

    account = Kora.Repo.get_by!(Account, slug: slug)

    if is_nil(Kora.Bienvenue.expediteur(account.id)) do
      IO.puts("Aucun expéditeur : KORA_WELCOME_FROM doit désigner un administrateur du club.")
    else
      membres =
        Kora.Repo.all(
          from u in User,
            where:
              u.account_id == ^account.id and u.active and u.role == "member" and
                is_nil(u.welcomed_at)
        )

      Enum.each(membres, &Kora.Bienvenue.envoyer/1)
      IO.puts("Bienvenue envoyée à #{length(membres)} membre(s).")
    end
  end

  @doc """
  Ouvre « Feedbacks » à tous, au lancement (D028) : le salon redevient ouvert
  et chaque membre actif y entre.

      bin/kora eval 'Kora.Release.ouvrir_feedbacks("patrimoware")'
  """
  def ouvrir_feedbacks(slug) do
    start_app()
    import Ecto.Query
    alias Kora.Accounts.{Account, User}
    alias Kora.Messaging.{Membership, Room}

    account = Kora.Repo.get_by!(Account, slug: slug)
    now = DateTime.truncate(DateTime.utc_now(), :second)

    {_, rooms} =
      from(r in Room,
        where: r.account_id == ^account.id and r.name == "Feedbacks" and r.type == "team",
        select: r.id
      )
      |> Kora.Repo.update_all(set: [type: "open", updated_at: now])

    rows =
      for room_id <- rooms,
          user_id <-
            Kora.Repo.all(
              from u in User, where: u.account_id == ^account.id and u.active, select: u.id
            ),
          do: %{room_id: room_id, user_id: user_id, inserted_at: now, updated_at: now}

    Kora.Repo.insert_all(Membership, rows,
      on_conflict: [set: [active: true, leaving_at: nil, updated_at: now]],
      conflict_target: [:room_id, :user_id]
    )

    IO.puts("Feedbacks ouvert à tous (#{length(rows)} adhésions).")
  end
end
