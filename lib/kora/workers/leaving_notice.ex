defmodule Kora.Workers.LeavingNotice do
  @moduledoc "Tells a member which rooms they will leave in a month, and when (D015)."
  use Oban.Worker, queue: :notifications, max_attempts: 3

  alias Kora.{Accounts, Emails, Mailer, Messaging, Repo}
  alias Kora.Messaging.Room

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"user_id" => user_id, "membership_ids" => ids}}) do
    user = Repo.get(Accounts.User, user_id)

    case user && Messaging.leaving_memberships(ids) do
      nil ->
        :ok

      [] ->
        :ok

      [first | _] = memberships ->
        account = Repo.get!(Accounts.Account, user.account_id)
        rooms = Enum.map(memberships, &Room.localize(&1.room, user.locale))
        url = Application.get_env(:kora, :club_url) || KoraWeb.Endpoint.url() <> "/salons"

        email = Emails.leaving(account, user, rooms, first.leaving_at, url)

        case Mailer.deliver(email) do
          {:ok, _} -> :ok
          {:error, reason} -> {:error, reason}
        end
    end
  end
end
