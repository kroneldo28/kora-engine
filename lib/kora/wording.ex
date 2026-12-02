defmodule Kora.Wording do
  @moduledoc """
  The words of an instance (D031, D032): « le club » and « salon » at
  Patrimoware, « Baraza » and « kibaraza » at Kwemou. Read from the config
  (`config/runtime.exs`), Patrimoware's words by default.

  « kibaraza » is masculine like « salon » and starts with a consonant: the
  same articles fit both (« le », « du », « ce »), only the noun changes.

  In another language (D033), each French word is looked up in the `wording`
  domain of Gettext (`priv/gettext/<lang>/LC_MESSAGES/wording.po`): the French
  word is the msgid, so « au club » and « dans Baraza » each get their own
  translation, article included (« im Club », « in Baraza »). A word without a
  translation stays French; « kibaraza » is the same in every language. A new
  instance adds its words to `@known` below, then `mix gettext.extract --merge`.
  """
  use Gettext, backend: KoraWeb.Gettext

  @defaults [
    place_in: "au club",
    open_label: "Ouvrir le club",
    admin_label: "admin du club",
    the_place: "le club",
    of_the_place: "du club",
    room: "salon",
    rooms: "salons"
  ]

  # The words of the known instances, so that `mix gettext.extract` keeps them
  # in `wording.pot`: Patrimoware's, then Baraza's (deploy/kwemou).
  @known [
    dgettext_noop("wording", "au club"),
    dgettext_noop("wording", "Ouvrir le club"),
    dgettext_noop("wording", "admin du club"),
    dgettext_noop("wording", "le club"),
    dgettext_noop("wording", "du club"),
    dgettext_noop("wording", "salon"),
    dgettext_noop("wording", "salons"),
    dgettext_noop("wording", "dans Baraza"),
    dgettext_noop("wording", "Ouvrir Baraza"),
    dgettext_noop("wording", "équipe Kwemou"),
    dgettext_noop("wording", "Baraza"),
    dgettext_noop("wording", "de Baraza"),
    dgettext_noop("wording", "kibaraza"),
    dgettext_noop("wording", "kibarazas")
  ]

  @doc false
  def known, do: @known

  @doc "The word in the language of the current process."
  def get(key) do
    word =
      Keyword.get(Application.get_env(:kora, :wording, []), key) || Keyword.fetch!(@defaults, key)

    if Kora.Locale.current() == "fr",
      do: word,
      else: Gettext.dgettext(KoraWeb.Gettext, "wording", word)
  end

  @doc "« salon » / « kibaraza »"
  def room, do: get(:room)
  @doc "« salons » / « kibarazas »"
  def rooms, do: get(:rooms)
  @doc "« Salon » / « Kibaraza »"
  def room_title, do: capitalize(room())
  @doc "« Salons » / « Kibarazas »"
  def rooms_title, do: capitalize(rooms())

  # Only the first letter: « salon » → « Salon », without lowering the rest.
  defp capitalize(<<first::utf8, rest::binary>>), do: String.upcase(<<first::utf8>>) <> rest
  defp capitalize(word), do: word
end
