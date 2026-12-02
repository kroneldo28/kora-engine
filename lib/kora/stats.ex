defmodule Kora.Stats do
  @moduledoc """
  The community at a glance, for administrators only (D015) — after the
  statistics page of Small Bets, without the public leaderboards.
  """
  import Ecto.Query

  alias Kora.Accounts.{Account, User}
  alias Kora.Messaging.{Attachment, Membership, Message, Reaction, Room}
  alias Kora.Repo
  alias KoraWeb.RoomLive.Fil

  def overview(%Account{id: account_id}, now \\ DateTime.utc_now()) do
    week = DateTime.add(now, -7, :day)
    month = DateTime.add(now, -30, :day)

    members =
      from(u in User,
        where: u.account_id == ^account_id and u.active and u.role != "administrator"
      )

    # Les salons seulement : une conversation privée ne se compte pas, même en
    # nombre de messages (D030).
    messages =
      from(m in Message,
        join: r in assoc(m, :room),
        where: r.account_id == ^account_id and m.active and r.type != "direct"
      )

    %{
      members: Repo.aggregate(members, :count),
      came_this_week:
        Repo.aggregate(where(members, [u], u.last_authenticated_at >= ^week), :count),
      messages_week: Repo.aggregate(where(messages, [m], m.inserted_at >= ^week), :count),
      messages_month: Repo.aggregate(where(messages, [m], m.inserted_at >= ^month), :count),
      reactions_month:
        Repo.aggregate(
          from(x in Reaction,
            join: m in subquery(messages),
            on: x.message_id == m.id,
            where: x.inserted_at >= ^month
          ),
          :count
        ),
      images_month:
        Repo.aggregate(
          from(a in Attachment,
            join: m in subquery(messages),
            on: a.message_id == m.id,
            where: a.inserted_at >= ^month
          ),
          :count
        ),
      per_day: per_day(messages, month),
      top_writers:
        from(m in subquery(messages),
          join: u in User,
          on: u.id == m.creator_id,
          where: m.inserted_at >= ^month,
          group_by: [u.id, u.name],
          order_by: [desc: count(m.id)],
          limit: 10,
          select: {u.name, count(m.id)}
        )
        |> Repo.all()
    }
  end

  # Messages per day over the last 30 days, Berlin time, days without any
  # at 0. Grouped here rather than in SQL: a time zone passed twice as a
  # parameter is two different expressions for PostgreSQL (the page crashed,
  # 18 September), and thirty days of a club are a few hundred rows.
  defp per_day(messages, since) do
    counts =
      from(m in subquery(messages), where: m.inserted_at >= ^since, select: m.inserted_at)
      |> Repo.all()
      |> Enum.frequencies_by(&Fil.local_date/1)

    today = Fil.local_date(DateTime.utc_now())
    for d <- 29..0//-1, day = Date.add(today, -d), do: {day, Map.get(counts, day, 0)}
  end

  @doc "Every room with its owners (administrators aside), its activity and its state."
  def rooms(%Account{id: account_id}) do
    last_messages =
      from m in Message,
        where: m.active,
        group_by: m.room_id,
        select: %{room_id: m.room_id, at: max(m.inserted_at)}

    rooms =
      from(r in Room,
        left_join: l in subquery(last_messages),
        on: l.room_id == r.id,
        where: r.account_id == ^account_id and r.active and r.type != "direct",
        order_by: [asc: r.position, asc: r.id],
        select: {r, l.at}
      )
      |> Repo.all()

    members =
      from(m in Membership,
        join: u in assoc(m, :user),
        where: m.active and u.active and u.role != "administrator",
        order_by: u.name,
        select: {m.room_id, %{name: u.name, leaving_at: m.leaving_at}}
      )
      |> Repo.all()
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    Enum.map(rooms, fn {room, last_at} ->
      %{room: room, last_at: last_at, members: Map.get(members, room.id, [])}
    end)
  end

  @doc "Every active member, with what an administrator needs to follow them (D017)."
  def members(%Account{id: account_id}) do
    counts =
      from m in Message,
        join: r in assoc(m, :room),
        where: m.active and r.type != "direct",
        group_by: m.creator_id,
        select: %{creator_id: m.creator_id, n: count(m.id), last_at: max(m.inserted_at)}

    from(u in User,
      left_join: c in subquery(counts),
      on: c.creator_id == u.id,
      where: u.account_id == ^account_id and u.active,
      order_by: [asc: u.name],
      select: %{user: u, messages: coalesce(c.n, 0), last_message_at: c.last_at}
    )
    |> Repo.all()
  end
end
