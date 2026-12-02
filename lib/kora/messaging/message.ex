defmodule Kora.Messaging.Message do
  @moduledoc "A message: text, images, or both. Stored as plain text, never as HTML."
  use Ecto.Schema
  import Ecto.Changeset
  use Gettext, backend: KoraWeb.Gettext

  @max_length 5000
  # Ecto passe `count: @max_length` : translate_error/1 le traduit par dngettext.
  @max_chars elem(
               dngettext_noop(
                 "errors",
                 "%{count} caractères au plus.",
                 "%{count} caractères au plus."
               ),
               0
             )

  schema "messages" do
    belongs_to :room, Kora.Messaging.Room
    belongs_to :creator, Kora.Accounts.User
    field :body, :string, default: ""
    field :client_message_id, Ecto.UUID
    field :active, :boolean, default: true
    field :deleted_at, :utc_datetime_usec
    belongs_to :deleted_by, Kora.Accounts.User
    field :edited_at, :utc_datetime_usec
    field :handled_at, :utc_datetime_usec
    belongs_to :handled_by, Kora.Accounts.User
    belongs_to :reply_to, __MODULE__
    has_many :attachments, Kora.Messaging.Attachment
    has_many :reactions, Kora.Messaging.Reaction
    has_many :mentions, Kora.Messaging.Mention

    # Display, computed when listing (D012): same author as the message above,
    # first message of a day, first message the reader has not seen.
    field :grouped, :boolean, virtual: true, default: false
    field :day_label, :string, virtual: true
    field :first_unread, :boolean, virtual: true, default: false
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(message, attrs, attachment_count) do
    message
    |> cast(attrs, [:body, :client_message_id, :reply_to_id])
    |> update_change(:body, &String.trim/1)
    |> validate_length(:body, max: @max_length, message: @max_chars)
    |> validate_not_empty(attachment_count)
    |> unique_constraint(:client_message_id)
  end

  defp validate_not_empty(changeset, 0) do
    case get_field(changeset, :body) do
      body when body in [nil, ""] ->
        add_error(
          changeset,
          :body,
          dgettext_noop("errors", "Écrivez un message ou joignez une image.")
        )

      _ ->
        changeset
    end
  end

  defp validate_not_empty(changeset, _), do: changeset

  def edit_changeset(message, attrs) do
    message
    |> Ecto.Changeset.cast(attrs, [:body])
    |> update_change(:body, &String.trim/1)
    |> validate_length(:body, max: @max_length, message: @max_chars)
    |> validate_not_empty(length(message.attachments))
    |> put_change(:edited_at, DateTime.utc_now())
  end
end
