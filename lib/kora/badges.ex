defmodule Kora.Badges do
  @moduledoc """
  Les anneaux autour des photos (D020).

  Trois anneaux — or, argent, bronze — pour les trois membres qui ont le plus
  écrit **la semaine passée**, du lundi au dimanche. Un anneau vert pour
  l'équipe, afin qu'on sache tout de suite à qui l'on parle.

  **L'équipe ne concourt pas** (D026) : son métier est d'écrire, elle prendrait
  le podium aux membres qu'il doit encourager. Les admins gardent toujours leur
  anneau vert.

  La semaine passée et non les sept derniers jours : un classement qui bouge à
  chaque heure ne se comprend pas, et personne ne peut plus le vérifier. Ici,
  il est fixe toute la semaine et se rejoue le lundi.

  Ce n'est pas un classement public (D015) : on voit l'anneau de quelqu'un sur
  sa photo, jamais la liste des positions.
  """
  use Gettext, backend: KoraWeb.Gettext

  import Ecto.Query

  alias Kora.Accounts.{Account, User}
  alias Kora.Messaging.Message
  alias Kora.Repo

  @podium [:or, :argent, :bronze]
  @minimum 3

  @type badge :: :or | :argent | :bronze | :equipe | nil

  @doc """
  Du lundi 00 h 00 au lundi suivant, la semaine avant celle de `now`.

  Les bornes se calculent au calendrier de Berlin — une semaine, ici, commence
  quand elle commence pour les membres — et reviennent en UTC, qui est ce que
  la base compare.
  """
  def last_week(now \\ DateTime.utc_now()) do
    lundi =
      now
      |> DateTime.shift_zone!(time_zone())
      |> DateTime.to_date()
      |> Date.beginning_of_week(:monday)

    {en_utc(Date.add(lundi, -7)), en_utc(lundi)}
  end

  defp en_utc(date) do
    date |> DateTime.new!(~T[00:00:00], time_zone()) |> DateTime.shift_zone!("Etc/UTC")
  end

  @doc """
  Les anneaux d'une communauté : `%{user_id => badge}`.

  Il faut au moins #{@minimum} messages dans la semaine pour monter sur le
  podium — sinon un seul message un dimanche soir vaudrait une médaille d'or.
  """
  def map(%Account{id: account_id} = account, now \\ DateTime.utc_now()) do
    {debut, fin} = last_week(now)

    podium =
      from(m in Message,
        join: r in assoc(m, :room),
        join: u in assoc(m, :creator),
        where: r.account_id == ^account_id and m.active and u.active,
        # Les salons seulement : une conversation privée ne fait pas monter sur le podium (D030).
        where: r.type != "direct",
        where: u.role != "administrator",
        where: m.inserted_at >= ^debut and m.inserted_at < ^fin,
        group_by: m.creator_id,
        having: count(m.id) >= @minimum,
        order_by: [desc: count(m.id), asc: m.creator_id],
        limit: 3,
        select: m.creator_id
      )
      |> Repo.all()
      |> Enum.zip(@podium)
      |> Map.new(fn {user_id, rang} -> {user_id, rang} end)

    Enum.reduce(equipe(account), podium, fn id, acc -> Map.put(acc, id, :equipe) end)
  end

  defp equipe(%Account{id: account_id}) do
    from(u in User,
      where: u.account_id == ^account_id and u.active and u.role == "administrator",
      select: u.id
    )
    |> Repo.all()
  end

  @doc "Ce que l'anneau veut dire, écrit — la couleur seule ne dit rien."
  # « Membre » vaut pour tout le monde : pas d'accord à faire, pas de « ou » (D026).
  def label(:or), do: gettext("Membre le plus actif la semaine passée")
  def label(:argent), do: gettext("2e membre le plus actif la semaine passée")
  def label(:bronze), do: gettext("3e membre le plus actif la semaine passée")
  def label(:equipe), do: Kora.Emails.wording(:admin_label)
  def label(_), do: nil

  @doc "La couleur de l'anneau, en dur : elle ne vient pas du thème, elle nomme un rang."
  def color(:or), do: "#c9a227"
  def color(:argent), do: "#9aa7ad"
  def color(:bronze), do: "#a97142"
  def color(:equipe), do: "#17795c"
  def color(_), do: nil

  defp time_zone, do: Application.get_env(:kora, :time_zone, "Europe/Berlin")
end
