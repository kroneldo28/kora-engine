defmodule Kora.Workers.DailyDigest do
  @moduledoc """
  Le seul e-mail du club (D020), chaque jour à 18 h, heure de Berlin.

  Un e-mail par personne au plus, seulement si ses salons ont du nouveau depuis
  sa dernière visite et son dernier récapitulatif, et jamais à quelqu'un qui a
  le club ouvert à cet instant. Il dit combien de messages par salon, combien
  sont des réponses aux siens, et mène à chaque salon d'un clic.
  """
  use Oban.Worker, queue: :notifications, max_attempts: 3, unique: [period: 3600]

  alias Kora.{Accounts, Emails, Mailer, Messaging, Repo}

  @impl Oban.Worker
  def perform(_job) do
    for account <- Repo.all(Accounts.Account), account.active do
      online = KoraWeb.Presence.online_user_ids(account)

      for user <- Messaging.digest_recipients(account.id),
          not MapSet.member?(online, user.id),
          rooms = Messaging.digest_for(user),
          rooms != [],
          do: send_digest(account, user, rooms)
    end

    # Reached only when the run went through: a crash above skips the ping,
    # and the monitoring service notices the missing evening.
    Kora.Pulsation.pulser(:digest)
  end

  defp send_digest(account, user, rooms) do
    url = Application.get_env(:kora, :club_url) || KoraWeb.Endpoint.url() <> "/salons"

    email =
      Emails.digest(
        account,
        user,
        rooms,
        url,
        KoraWeb.Endpoint.url() <> "/reglages",
        &room_url/1
      )

    with {:ok, _} <- Mailer.deliver(email), do: Messaging.mark_digest_sent(user)
  end

  # Par l'application hôte quand il y en a une (D010) : on arrive dans le
  # salon, déjà connecté, au lieu d'un formulaire d'entrée.
  defp room_url(room) do
    case Application.get_env(:kora, :room_url) do
      template when is_binary(template) and template != "" ->
        String.replace(template, "{id}", Integer.to_string(room.id))

      _ ->
        KoraWeb.Endpoint.url() <> "/salons/#{room.id}"
    end
  end
end
