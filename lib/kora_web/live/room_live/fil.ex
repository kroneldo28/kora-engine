defmodule KoraWeb.RoomLive.Fil do
  @moduledoc """
  How a list of messages reads (D012), computed once when listing:

  - `grouped` — same author as the message above, same day: the bubble
    drops the name and avatar, as in any messenger (Ronel, D018 — no time
    window: two messages in a row are one voice);
  - `day_label` — first message of a day: « Aujourd'hui », « Hier »,
    « lundi 14 septembre »;
  - `first_unread` — the first message of someone else the reader had not
    seen at the start of this visit: the « Nouveaux messages » line.
  """

  use Gettext, backend: KoraWeb.Gettext

  # Days and months in the reader's language (D033).
  defp jour(n) do
    Enum.at(
      [
        gettext("lundi"),
        gettext("mardi"),
        gettext("mercredi"),
        gettext("jeudi"),
        gettext("vendredi"),
        gettext("samedi"),
        gettext("dimanche")
      ],
      n - 1
    )
  end

  defp mois(n) do
    Enum.at(
      [
        gettext("janvier"),
        gettext("février"),
        gettext("mars"),
        gettext("avril"),
        gettext("mai"),
        gettext("juin"),
        gettext("juillet"),
        gettext("août"),
        gettext("septembre"),
        gettext("octobre"),
        gettext("novembre"),
        gettext("décembre")
      ],
      n - 1
    )
  end

  @doc "Decorates `messages` (oldest first) following `previous`, the message shown just above."
  def decorate(messages, opts \\ []) do
    previous = Keyword.get(opts, :previous)
    last_read_at = Keyword.get(opts, :last_read_at)
    reader_id = Keyword.get(opts, :reader_id)
    today = Keyword.get_lazy(opts, :today, fn -> local_date(DateTime.utc_now()) end)

    {decorated, _, _} =
      Enum.reduce(messages, {[], previous, false}, fn m, {acc, prev, unread_seen} ->
        date = local_date(m.inserted_at)
        new_day = is_nil(prev) or local_date(prev.inserted_at) != date

        unread =
          not unread_seen and not is_nil(last_read_at) and m.creator_id != reader_id and
            DateTime.compare(m.inserted_at, last_read_at) == :gt

        m = %{
          m
          | day_label: if(new_day, do: day_label(date, today)),
            grouped: not new_day and not unread and grouped?(prev, m),
            first_unread: unread
        }

        {[m | acc], m, unread_seen or unread}
      end)

    Enum.reverse(decorated)
  end

  defp grouped?(prev, m), do: prev.creator_id == m.creator_id

  def local_date(%DateTime{} = at) do
    at
    |> DateTime.shift_zone!(Application.get_env(:kora, :time_zone, "Etc/UTC"))
    |> DateTime.to_date()
  end

  def local_time(%DateTime{} = at) do
    at
    |> DateTime.shift_zone!(Application.get_env(:kora, :time_zone, "Etc/UTC"))
    |> Calendar.strftime("%H:%M")
  end

  @doc "« septembre 2026 », « September 2026 »"
  def month_year(%DateTime{} = at) do
    date = local_date(at)
    gettext("%{month} %{year}", month: mois(date.month), year: date.year)
  end

  @doc "« 14/09/2026 », « 14.09.2026 » in German (D033)."
  def numeric_date(%Date{} = date) do
    gettext("%{day}/%{month}/%{year}",
      day: pad(date.day),
      month: pad(date.month),
      year: date.year
    )
  end

  @doc "« 14/09 », « 14.09. » in German (D033)."
  def numeric_day(%Date{} = date),
    do: gettext("%{day}/%{month}", day: pad(date.day), month: pad(date.month))

  defp pad(n), do: n |> Integer.to_string() |> String.pad_leading(2, "0")

  def day_label(date, today) do
    case Date.diff(today, date) do
      0 -> gettext("Aujourd'hui")
      1 -> gettext("Hier")
      _ -> long_date(date, today)
    end
  end

  defp long_date(date, today) do
    values = [weekday: jour(Date.day_of_week(date)), day: date.day, month: mois(date.month)]

    if date.year == today.year,
      do: gettext("%{weekday} %{day} %{month}", values),
      else: gettext("%{weekday} %{day} %{month} %{year}", [year: date.year] ++ values)
  end
end
