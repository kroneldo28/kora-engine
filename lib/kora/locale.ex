defmodule Kora.Locale do
  @moduledoc """
  The language of the interface (D033): French — the source of every text —,
  English, German or Italian.

  Each member has one (`users.lang`), given by the host in the pass (claim
  `lang`), French until then. It applies to the pages (`KoraWeb.Locale`) and
  to the e-mails sent to that member (`with_user/2`).
  """

  @supported ~w(fr en de it)
  @default "fr"

  @doc "The supported languages, French first."
  def supported, do: @supported

  def default, do: @default

  def valid?(lang), do: lang in @supported

  @doc "The member's language, or French."
  def of(%{lang: lang}) when lang in @supported, do: lang
  def of(_), do: @default

  @doc "Sets the language of the current process (a request, a LiveView, a job)."
  def put(lang) do
    Gettext.put_locale(KoraWeb.Gettext, if(valid?(lang), do: lang, else: @default))
  end

  @doc "The language of the current process."
  def current, do: Gettext.get_locale(KoraWeb.Gettext)

  @doc "Runs `fun` in the member's language — for what is written to them (e-mails)."
  def with_user(user, fun), do: Gettext.with_locale(KoraWeb.Gettext, of(user), fun)
end
