defmodule Kora.Workers.Welcome do
  @moduledoc "Envoie le message de bienvenue d'un membre, en arrière-plan (D030)."
  use Oban.Worker,
    queue: :notifications,
    max_attempts: 3,
    unique: [keys: [:user_id], period: :infinity]

  alias Kora.{Accounts, Bienvenue, Repo}

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"user_id" => user_id}}) do
    case Repo.get(Accounts.User, user_id) do
      nil ->
        :ok

      membre ->
        case Bienvenue.envoyer(membre) do
          {:error, :sans_expediteur} -> {:cancel, :sans_expediteur}
          {:error, raison} -> {:error, raison}
          _ -> :ok
        end
    end
  end
end
