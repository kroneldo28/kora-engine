defmodule Kora.Bienvenue do
  @moduledoc """
  Le message de bienvenue (D030) : un message privé à chaque nouveau membre,
  une fois, depuis le compte de l'équipe désigné par `:bienvenue_de` — Aminata
  aujourd'hui, le concierge demain (F23). Il arrive dans la liste des
  conversations privées ; on peut y répondre comme à n'importe quel message.

  Sans expéditeur configuré, rien ne part, et rien n'est marqué : le membre le
  recevra quand l'expéditeur existera.

  Le texte est celui de Patrimoware (le Club) : une autre instance ne
  configure pas `KORA_WELCOME_FROM` tant qu'elle n'a pas le sien — Baraza
  (Kwemou, D031) ne l'envoie pas (D036).

  **La bienvenue de l'hôte** (D043) : le laissez-passer peut porter
  `"welcome" => %{"from" => "<sub de l'expéditeur>", "text" => "..."}`. Tant
  que le membre n'est jamais venu, à la synchronisation (D044) ou à l'entrée,
  la première des deux, Kora ouvre la conversation privée entre l'expéditeur
  et lui et y poste le texte, au nom de l'expéditeur, comme un message
  ordinaire. Elle tient lieu de la bienvenue
  de l'instance : une seule marque, `welcomed_at`, pour les deux — un membre
  ne reçoit jamais qu'un message de bienvenue.
  """
  import Ecto.Query
  require Logger

  alias Kora.Accounts.User
  alias Kora.{Direct, Messaging, Repo}

  @doc "Envoie le message de bienvenue à ce membre, s'il ne l'a pas déjà reçu."
  def envoyer(%User{} = membre) do
    membre = Repo.reload!(membre)

    cond do
      not is_nil(membre.welcomed_at) -> :deja
      User.admin?(membre) or not membre.active -> :non
      expediteur = expediteur(membre.account_id) -> poster(expediteur, membre)
      true -> {:error, :sans_expediteur}
    end
  end

  defp poster(expediteur, membre) do
    room = Direct.trouver_ou_creer(expediteur, membre)

    attrs = %{
      "body" => texte(membre.locale, prenom(membre.name), prenom(expediteur.name)),
      "client_message_id" => Ecto.UUID.generate()
    }

    with {:ok, _message} <- Messaging.create_message(expediteur, room, attrs) do
      membre |> Ecto.Changeset.change(welcomed_at: DateTime.utc_now()) |> Repo.update!()
      :ok
    end
  end

  @doc "Le compte qui souhaite la bienvenue : un administrateur actif, désigné par son adresse."
  def expediteur(account_id) do
    case Application.get_env(:kora, :bienvenue_de) do
      email when is_binary(email) and email != "" ->
        Repo.one(
          from u in User,
            where:
              u.account_id == ^account_id and u.active and u.role == "administrator" and
                u.email_address == ^String.downcase(email)
        )

      _ ->
        nil
    end
  end

  @texte_hote_max 2000

  @doc """
  La bienvenue que l'hôte demande pour le membre `sub` (claim `welcome`,
  D043) : `{expediteur, texte}`, ou `nil` si le claim manque ou ne passe pas.

  `from` doit désigner un membre actif déjà connu de l'instance (son `sub`
  chez l'hôte), autre que le membre lui-même ; `text` est nettoyé par
  `texte_de_l_hote/1` et ne doit pas être vide. Jamais un refus du
  laissez-passer.
  """
  def de_l_hote(account_id, sub, %{"from" => from, "text" => text})
      when is_binary(from) and from != "" and is_binary(text) and from != sub do
    with texte when texte != "" <- texte_de_l_hote(text),
         %User{} = expediteur <-
           Repo.get_by(User, account_id: account_id, external_id: from, active: true) do
      {expediteur, texte}
    else
      _ -> nil
    end
  end

  def de_l_hote(_account_id, _sub, _claim), do: nil

  @doc """
  Le texte de bienvenue de l'hôte, en texte brut : fins de ligne ramenées à
  `\n`, caractères de contrôle retirés sauf les retours à la ligne, blancs
  du début et de la fin ôtés, coupé à 2000 caractères.
  """
  def texte_de_l_hote(text) when is_binary(text) do
    text
    |> String.replace(~r/\r\n?/u, "\n")
    |> String.replace(~r/(?!\n)[[:cntrl:]]/u, "")
    |> String.trim()
    |> String.slice(0, @texte_hote_max)
    |> String.trim_trailing()
  end

  @doc """
  Poste la bienvenue de l'hôte dans la conversation privée de l'expéditeur
  avec le membre, une fois pour toujours : la marque `welcomed_at` est prise
  avant l'envoi (deux entrées simultanées n'envoient qu'un message) et rendue
  si l'envoi échoue. Le message passe par `Kora.Messaging.create_message/3`,
  comme celui qu'un membre écrit : non lu chez le membre, conversation en
  tête de sa liste, mêmes diffusions et notifications.
  """
  def envoyer_de_l_hote(%User{} = membre, {%User{} = expediteur, texte}) do
    cond do
      membre.id == expediteur.id -> {:error, :soi_meme}
      not marquer(membre) -> {:error, :deja}
      true -> poster_de_l_hote(expediteur, membre, texte)
    end
  end

  defp marquer(membre) do
    {n, _} =
      from(u in User, where: u.id == ^membre.id and is_nil(u.welcomed_at))
      |> Repo.update_all(set: [welcomed_at: DateTime.utc_now()])

    n == 1
  end

  # On vérifie avant d'ouvrir la conversation : un refus ne laisse pas de
  # conversation vide dans les deux listes.
  defp poster_de_l_hote(expediteur, membre, texte) do
    attrs = %{"body" => texte, "client_message_id" => Ecto.UUID.generate()}

    with :ok <- Direct.peut_ecrire(expediteur, membre),
         room = Direct.trouver_ou_creer(expediteur, membre),
         {:ok, message} <- Messaging.create_message(expediteur, room, attrs) do
      {:ok, message}
    else
      erreur ->
        from(u in User, where: u.id == ^membre.id)
        |> Repo.update_all(set: [welcomed_at: nil])

        Logger.warning("Bienvenue de l'hôte non envoyée : #{inspect(erreur)}")
        erreur
    end
  end

  defp prenom(nom), do: nom |> to_string() |> String.split() |> List.first() || ""

  @doc "Le texte, dans la langue du membre."
  def texte("de", prenom, signature) do
    """
    Guten Tag #{prenom},

    willkommen im **Club Patrimoware**! Ich bin #{signature} aus unserem Team und freue mich, Sie hier zu begrüßen.

    Im Club tauschen sich die Eigentümerinnen und Eigentümer von Patrimoware untereinander und mit unserem Team aus. Ein paar Hinweise für den Anfang:

    - **Ankündigungen**: Neuigkeiten von Patrimoware.
    - **Ihre Räume**: Patrimoware ordnet Sie den Räumen zu, die zu Ihrer Situation passen.
    - Um jemanden zu erwähnen, tippen Sie **@** und den Vornamen.
    - Über die Karte eines Mitglieds können Sie ihm eine **private Nachricht** schreiben — oder mir einfach hier antworten.

    Eine Frage zu Patrimoware oder zu Ihrem Vorhaben? Schreiben Sie mir hier, ich antworte Ihnen.

    Bis bald,
    #{signature}
    """
    |> String.trim()
  end

  def texte(_fr, prenom, signature) do
    """
    Bonjour #{prenom},

    bienvenue au **Club Patrimoware** ! Je suis #{signature}, de l'équipe, et je suis ravie de vous y accueillir.

    Le Club, c'est l'endroit où les propriétaires de Patrimoware échangent entre eux et avec notre équipe. Quelques repères pour commencer :

    - **Annonces** : les nouvelles de Patrimoware.
    - **Vos salons** : Patrimoware vous place dans ceux qui correspondent à votre situation.
    - Pour nommer quelqu'un dans un message, tapez **@** suivi de son prénom.
    - Depuis la fiche d'un membre, vous pouvez lui écrire un **message privé** — ou simplement me répondre ici.

    Une question sur Patrimoware ou sur votre projet ? Écrivez-moi ici, je vous réponds.

    À très bientôt,
    #{signature}
    """
    |> String.trim()
  end
end
