defmodule Kora.Repo.Migrations.Mentions do
  @moduledoc """
  Les mentions « @ » (D027) : qui un message nomme. Une ligne par message et
  par membre nommé ; elles partent avec le message ou le membre.
  """
  use Ecto.Migration

  def change do
    create table(:mentions) do
      add :message_id, references(:messages, on_delete: :delete_all), null: false
      add :user_id, references(:users, on_delete: :delete_all), null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:mentions, [:message_id, :user_id])
    create index(:mentions, [:user_id])
  end
end
