defmodule Kora.Messaging.Room do
  @moduledoc """
  A room. `open`: every member; `managed`: computed by the host (D010);
  `team`: administrators only (D028); `direct`: a private conversation
  between exactly two members, which administrators never enter (D030).

  A managed room the host marks `archived` (D034) is read-only: its members
  read it, nobody writes in it any more (an administrator may still delete a
  message). Once `:archive_readable_days` have passed since `archived_at`, it
  is retired (`retired_at`): no member reaches it any more, and no pass brings
  it back; its data stays in the database, for the operators only.

  A managed room the host marks `members_visible` (D036) shows its active
  members to one another from their first visit, without their having written
  (D015 otherwise: someone is seen when they write). An archived room keeps
  the setting.

  A managed room whose description the host sends (D037, `description_by_host`)
  takes it from every pass, and nobody edits it in Kora any more.
  """
  use Ecto.Schema
  import Ecto.Changeset

  schema "rooms" do
    belongs_to :account, Kora.Accounts.Account
    field :name, :string
    field :description, :string
    field :position, :integer, default: 0
    field :type, :string, default: "open"
    field :key, :string
    field :translations, :map, default: %{}
    field :admins_only, :boolean, default: false
    field :idle_since, :utc_datetime_usec
    field :messages_count, :integer, default: 0
    field :last_active_at, :utc_datetime_usec
    field :active, :boolean, default: true
    # Le message épinglé du salon, un seul, posé par l'équipe (D030).
    belongs_to :pinned_message, Kora.Messaging.Message
    belongs_to :pinned_by, Kora.Accounts.User
    field :pinned_at, :utc_datetime_usec
    # Archivé par l'hôte (D034) : lecture seule ; retiré au bout du délai de
    # lecture, hors de portée de tout membre, données gardées en base.
    field :archived_at, :utc_datetime
    field :retired_at, :utc_datetime
    # Membres visibles dès l'entrée (D036) : posé par l'hôte dans le
    # laissez-passer ; sinon, on découvre quelqu'un quand il écrit (D015).
    field :members_visible, :boolean, default: false
    # Description tenue par l'hôte (D037) : remplacée à chaque laissez-passer,
    # plus modifiable dans Kora.
    field :description_by_host, :boolean, default: false
    # Pour un message privé : l'autre personne, vue par le lecteur (D030).
    field :interlocuteur, :map, virtual: true
    field :unread, :boolean, virtual: true, default: false
    field :unread_count, :integer, virtual: true, default: 0
    # Messages non lus qui nomment le lecteur (D027).
    field :mention_count, :integer, virtual: true, default: 0
    timestamps(type: :utc_datetime)
  end

  def changeset(room, attrs) do
    room
    |> cast(attrs, [:name, :description, :position])
    |> validate_required([:name])
    |> validate_length(:name, max: 60)
    |> validate_length(:description, max: 200)
  end

  def direct?(%__MODULE__{type: "direct"}), do: true
  def direct?(_), do: false

  @doc "Its members see one another from their first visit (D036)."
  def members_visible?(%__MODULE__{members_visible: true}), do: true
  def members_visible?(_), do: false

  @doc "Its description is the host's (D037): no one edits it in Kora."
  def description_by_host?(%__MODULE__{description_by_host: true}), do: true
  def description_by_host?(_), do: false

  @doc "Archived by the host (D034): read-only."
  def archived?(%__MODULE__{archived_at: %DateTime{}}), do: true
  def archived?(_), do: false

  @doc "The room as a member reads it: name and description in their language, if translated."
  def localize(%__MODULE__{} = room, locale) do
    case Map.get(room.translations || %{}, locale) do
      %{} = t ->
        %{room | name: t["name"] || room.name, description: t["description"] || room.description}

      _ ->
        room
    end
  end
end
