defmodule Kora.Emails do
  @moduledoc """
  The two e-mails of the community: signing in, and a new message.

  Written to the reader, with "vous" (D009). Each e-mail says what happened,
  what to do, and why the reader receives it.
  """
  use Gettext, backend: KoraWeb.Gettext

  import Swoosh.Email

  alias Kora.Accounts.{Account, User}
  alias KoraWeb.RoomLive.Fil

  def sign_in(%Account{} = account, %User{} = user, url, code) do
    Kora.Locale.with_user(user, fn ->
      place = account.name

      base(account, user)
      |> subject(gettext("Votre lien pour entrer dans %{place}", place: place))
      |> text_body("""
      #{gettext("Bonjour %{name},", name: user.name)}

      #{gettext("Pour entrer dans %{place}, ouvrez ce lien :", place: place)}
      #{url}

      #{gettext("Sur un autre appareil, tapez plutôt ce code :")} #{format_code(code)}

      #{gettext("Le lien et le code servent une seule fois et expirent dans 20 minutes.")}

      #{gettext("Vous n'avez rien demandé ? Ignorez cet e-mail : personne n'entre sans ce lien.")}
      """)
      |> html_body(
        layout(account, """
        <p>#{escape(gettext("Bonjour %{name},", name: user.name))}</p>
        <p>#{escape(gettext("Pour entrer dans %{place}, ouvrez ce lien :", place: place))}</p>
        <p><a href="#{escape(url)}" style="#{button_style()}">#{escape(gettext("Entrer dans %{place}", place: place))}</a></p>
        <p>#{escape(gettext("Sur un autre appareil, tapez plutôt ce code :"))}</p>
        <p style="font-family:Menlo,Consolas,monospace;font-size:24px;letter-spacing:4px;color:%c:text%">#{format_code(code)}</p>
        <p style="color:%c:muted%">#{escape(gettext("Le lien et le code servent une seule fois et expirent dans 20 minutes."))}</p>
        <p style="color:%c:muted%">#{escape(gettext("Vous n'avez rien demandé ? Ignorez cet e-mail : personne n'entre sans ce lien."))}</p>
        """)
      )
    end)
  end

  @doc "The daily digest (D014): what is new in the member's rooms, one e-mail a day at most."
  def digest(%Account{} = account, %User{} = user, rooms, url, settings_url, lien_salon \\ nil) do
    Kora.Locale.with_user(user, fn ->
      digest_in_locale(account, user, rooms, url, settings_url, lien_salon)
    end)
  end

  defp digest_in_locale(account, user, rooms, url, settings_url, lien_salon) do
    total = rooms |> Enum.map(&elem(&1, 1)) |> Enum.sum()
    # Pour vous : les réponses à vos messages et les mentions de votre nom (D027).
    pour_vous = rooms |> Enum.map(&(elem(&1, 2) + elem(&1, 3))) |> Enum.sum()
    une_fois = gettext("Un seul e-mail par jour, et seulement s'il y a du nouveau pour vous.")

    base(account, user)
    |> subject(sujet(total, pour_vous))
    |> text_body("""
    #{gettext("Bonjour %{name},", name: user.name)}

    #{gettext("Depuis votre dernière visite :")}
    #{Enum.map_join(rooms, "\n", &ligne_texte(&1, lien_salon))}

    #{gettext("Tout lire :")} #{url}

    #{une_fois}
    #{gettext("Pour ne plus en recevoir :")} #{settings_url}
    """)
    |> html_body(
      layout(account, """
      <p>#{escape(gettext("Bonjour %{name},", name: user.name))}</p>
      <p>#{escape(gettext("Depuis votre dernière visite :"))}</p>
      #{Enum.map_join(rooms, &bloc_salon(&1, lien_salon))}
      <p><a href="#{escape(url)}" style="#{button_style()}">#{escape(wording(:open_label))}</a></p>
      <p style="color:%c:muted%;font-size:13px">#{escape(une_fois)}
      <a href="#{escape(settings_url)}" style="color:%c:muted%">#{escape(gettext("Ne plus recevoir ces e-mails"))}</a></p>
      """)
    )
  end

  # « 3 réponses » compte deux fois si on l'ajoute au total : les réponses sont
  # des messages comme les autres, elles se disent à part.
  defp sujet(total, 0),
    do:
      gettext("Du nouveau %{place_in} : %{messages}",
        place_in: wording(:place_in),
        messages: messages(total)
      )

  defp sujet(total, pour_vous),
    do:
      gettext("Du nouveau %{place_in} : %{messages}, dont %{count} pour vous",
        place_in: wording(:place_in),
        messages: messages(total),
        count: pour_vous
      )

  @doc "A word of the instance (D031): see `Kora.Wording`."
  def wording(key), do: Kora.Wording.get(key)

  # « dont 1 réponse à vos messages, 2 messages qui vous nomment »
  defp detail(reponses, mentions) do
    [
      reponses > 0 &&
        ngettext("%{count} réponse à vos messages", "%{count} réponses à vos messages", reponses),
      mentions > 0 &&
        ngettext(
          "%{count} message qui vous nomme",
          "%{count} messages qui vous nomment",
          mentions
        )
    ]
    |> Enum.filter(& &1)
    |> Enum.join(", ")
  end

  defp ligne_texte({room, n, reponses, mentions}, lien_salon) do
    detail =
      case detail(reponses, mentions) do
        "" -> ""
        texte -> " " <> gettext("(dont %{detail})", detail: texte)
      end

    lien = if lien_salon, do: " — #{lien_salon.(room)}", else: ""
    "- #{room.name} : #{messages(n)}#{detail}#{lien}"
  end

  defp bloc_salon({room, n, reponses, mentions}, lien_salon) do
    detail =
      case detail(reponses, mentions) do
        "" ->
          ""

        texte ->
          " <span style=\"color:%c:accent%\">· #{escape(gettext("dont %{detail}", detail: texte))}</span>"
      end

    bouton =
      if lien_salon,
        do:
          "<a href=\"#{escape(lien_salon.(room))}\" style=\"#{button_style(:discret)}\">#{escape(gettext("Ouvrir %{room}", room: room.name))}</a>",
        else: ""

    """
    <table role="presentation" width="100%" style="border-collapse:collapse;margin-bottom:10px"><tr>
      <td style="padding:12px 14px;border:1px solid %c:border%;border-radius:%c:card_radius%;background:%c:card%">
        <div><strong>#{escape(room.name)}</strong> : #{messages(n)}#{detail}</div>
        <div style="padding-top:8px">#{bouton}</div>
      </td>
    </tr></table>
    """
  end

  @doc "The member no longer qualifies for some rooms: they stay a month (D015)."
  def leaving(%Account{} = account, %User{} = user, rooms, until, url) do
    Kora.Locale.with_user(user, fn -> leaving_in_locale(account, user, rooms, until, url) end)
  end

  defp leaving_in_locale(account, user, rooms, until, url) do
    names = Enum.map(rooms, & &1.name)
    date = Fil.numeric_date(DateTime.to_date(until))

    sujet =
      case names do
        [name] ->
          gettext("Vous quitterez bientôt « %{room} »", room: name)

        _ ->
          gettext("Vous quitterez bientôt %{count} %{rooms}",
            count: length(names),
            rooms: Kora.Wording.rooms()
          )
      end

    plus_a_jour =
      case names do
        [_] ->
          gettext("Vos données dans %{host} ne correspondent plus à ce %{room} :",
            host: account_host(),
            room: Kora.Wording.room()
          )

        _ ->
          gettext("Vos données dans %{host} ne correspondent plus à ces %{rooms} :",
            host: account_host(),
            rooms: Kora.Wording.rooms()
          )
      end

    erreur =
      gettext("Si c'est une erreur, corrigez vos données dans %{host} : vous resterez.",
        host: account_host()
      )

    base(account, user)
    |> subject(sujet)
    |> text_body("""
    #{gettext("Bonjour %{name},", name: user.name)}

    #{plus_a_jour}
    #{Enum.map_join(names, "\n", &"- #{&1}")}

    #{gettext("Vous y gardez accès jusqu'au %{date}, le temps de dire au revoir ou de retrouver un échange.", date: date)}
    #{erreur}

    #{wording(:open_label)} : #{url}
    """)
    |> html_body(
      layout(account, """
      <p>#{escape(gettext("Bonjour %{name},", name: user.name))}</p>
      <p>#{escape(plus_a_jour)}</p>
      <ul style="padding-left:18px">#{Enum.map_join(names, &"<li><strong>#{escape(&1)}</strong></li>")}</ul>
      <p>#{gettext("Vous y gardez accès jusqu'au %{date}, le temps de dire au revoir ou de retrouver un échange.", date: "<strong>#{date}</strong>")}</p>
      <p style="color:%c:muted%">#{escape(erreur)}</p>
      <p><a href="#{escape(url)}" style="#{button_style()}">#{escape(wording(:open_label))}</a></p>
      """)
    )
  end

  defp account_host, do: Application.get_env(:kora, :host_name) || gettext("l'application")

  defp messages(n), do: ngettext("1 nouveau message", "%{count} nouveaux messages", n)

  defp base(account, user) do
    {from_name, from_address} = Application.fetch_env!(:kora, :mail_from)

    new()
    |> to({user.name, user.email_address})
    |> from({account.name || from_name, from_address})
    |> maybe_reply_to()
  end

  defp maybe_reply_to(email) do
    case Application.get_env(:kora, :mail_reply_to) do
      nil -> email
      address -> reply_to(email, address)
    end
  end

  @doc false
  def excerpt(message) do
    body = String.trim(message.body || "")
    images = length(message.attachments || [])

    cond do
      body == "" -> ngettext("(une image)", "(%{count} images)", images)
      String.length(body) > 400 -> String.slice(body, 0, 400) <> "…"
      true -> body
    end
  end

  defp format_code(code), do: String.slice(code, 0, 3) <> " " <> String.slice(code, 3, 3)

  defp button_style(variante \\ :plein)

  defp button_style(:plein),
    do:
      "display:inline-block;padding:10px 18px;background:%c:primary%;color:%c:on_primary%;text-decoration:none;border-radius:%c:radius%;font-weight:600"

  # Un bouton par salon, mais discret : c'est une liste, pas dix appels à l'action.
  defp button_style(:discret),
    do:
      "display:inline-block;padding:7px 12px;background:%c:soft%;color:%c:primary%;text-decoration:none;border:1px solid %c:soft_border%;border-radius:%c:radius%;font-size:13px;font-weight:600"

  defp layout(account, inner) do
    """
    <!doctype html>
    <html lang="#{Kora.Locale.current()}"><body style="margin:0;padding:24px;background:%c:background%;font-family:%c:font%;font-size:15px;line-height:1.5;color:%c:text%">
    <div style="max-width:520px;margin:0 auto">
    <p style="font-weight:700;color:%c:title%;margin:0 0 20px;font-family:%c:title_font%;font-size:%c:title_size%">#{escape(account.name)}</p>
    #{inner}
    </div></body></html>
    """
    |> colorer(account.theme)
  end

  # Les couleurs des e-mails suivent le thème de la communauté (D032) : les verts de
  # Patrimoware par défaut, la charte de Kwemou (Crème, Terre, Encre) pour Baraza.
  @palettes %{
    "kwemou" => %{
      background: "#f5ead8",
      card: "#f9f4ed",
      text: "#201e1d",
      title: "#201e1d",
      title_font: "Caprasimo,Georgia,serif",
      title_size: "22px",
      font: "Figtree,-apple-system,Segoe UI,Arial,sans-serif",
      primary: "#c67139",
      on_primary: "#201e1d",
      muted: "#645c50",
      accent: "#8c491a",
      border: "#dcd3c4",
      soft: "#ffe1d0",
      soft_border: "#ffc6a5",
      radius: "999px",
      card_radius: "16px"
    }
  }

  @palette_par_defaut %{
    background: "#ffffff",
    card: "#ffffff",
    text: "#14201c",
    title: "#0d3b2e",
    title_font: "inherit",
    title_size: "15px",
    font: "-apple-system,Segoe UI,Inter,Arial,sans-serif",
    primary: "#0d3b2e",
    on_primary: "#ffffff",
    muted: "#4c5c56",
    accent: "#17795c",
    border: "#dde4e0",
    soft: "#e4efe9",
    soft_border: "#c3dcce",
    radius: "6px",
    card_radius: "6px"
  }

  @doc false
  def palette(theme), do: Map.get(@palettes, theme, @palette_par_defaut)

  defp colorer(html, theme) do
    Enum.reduce(palette(theme), html, fn {cle, valeur}, acc ->
      String.replace(acc, "%c:#{cle}%", valeur)
    end)
  end

  defp escape(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
