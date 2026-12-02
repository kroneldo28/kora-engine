defmodule Kora.Repo.Migrations.CreateSalon do
  use Ecto.Migration

  # The minimal community (D009): accounts, members, magic-link auth,
  # open rooms, messages with image attachments.
  def change do
    execute "create extension if not exists citext", "drop extension if exists citext"

    create table(:accounts) do
      add :name, :string, null: false
      add :slug, :string, null: false
      add :join_code, :string, null: false
      add :theme, :string, null: false, default: "light"
      add :active, :boolean, null: false, default: true
      timestamps(type: :utc_datetime)
    end

    create unique_index(:accounts, [:slug])
    create unique_index(:accounts, [:join_code])

    create table(:users) do
      add :account_id, references(:accounts, on_delete: :restrict), null: false
      add :name, :string, null: false
      add :email_address, :citext, null: false
      add :role, :string, null: false, default: "member"
      add :notify_by_email, :boolean, null: false, default: true
      add :active, :boolean, null: false, default: true
      add :last_authenticated_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create unique_index(:users, [:account_id, :email_address])
    create constraint(:users, :users_role, check: "role in ('member', 'administrator')")

    # Only hashes are stored: a leaked table does not open anyone's session.
    create table(:auth_tokens) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :token_hash, :binary, null: false
      add :code_hash, :binary, null: false
      add :attempts, :integer, null: false, default: 0
      add :used_at, :utc_datetime
      add :expires_at, :utc_datetime, null: false
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:auth_tokens, [:token_hash])
    create index(:auth_tokens, [:user_id])

    create table(:sessions) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :token_hash, :binary, null: false
      add :user_agent, :string
      add :last_active_at, :utc_datetime, null: false
      timestamps(type: :utc_datetime)
    end

    create unique_index(:sessions, [:token_hash])
    create index(:sessions, [:user_id])

    create table(:rooms) do
      add :account_id, references(:accounts, on_delete: :restrict), null: false
      add :name, :string, null: false
      add :description, :string
      add :position, :integer, null: false, default: 0
      add :type, :string, null: false, default: "open"
      add :messages_count, :integer, null: false, default: 0
      add :last_active_at, :utc_datetime_usec
      add :active, :boolean, null: false, default: true
      timestamps(type: :utc_datetime)
    end

    create index(:rooms, [:account_id, :position])
    create constraint(:rooms, :rooms_type, check: "type in ('open')")

    create table(:memberships) do
      add :room_id, references(:rooms, on_delete: :restrict), null: false
      add :user_id, references(:users, on_delete: :restrict), null: false
      add :last_read_at, :utc_datetime_usec
      add :notified_at, :utc_datetime_usec
      add :active, :boolean, null: false, default: true
      timestamps(type: :utc_datetime)
    end

    create unique_index(:memberships, [:room_id, :user_id])
    create index(:memberships, [:user_id])

    create table(:messages) do
      add :room_id, references(:rooms, on_delete: :restrict), null: false
      add :creator_id, references(:users, on_delete: :restrict), null: false
      add :body, :text, null: false, default: ""
      add :client_message_id, :uuid, null: false
      add :active, :boolean, null: false, default: true
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:messages, [:client_message_id])
    create index(:messages, [:room_id, :id])

    create table(:attachments) do
      add :message_id, references(:messages, on_delete: :restrict), null: false
      add :storage_key, :string, null: false
      add :filename, :string, null: false
      add :content_type, :string, null: false
      add :byte_size, :integer, null: false
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:attachments, [:storage_key])
    create index(:attachments, [:message_id])

    create constraint(:attachments, :attachments_images_only,
             check: "content_type in ('image/jpeg', 'image/png', 'image/webp', 'image/gif')"
           )
  end
end
