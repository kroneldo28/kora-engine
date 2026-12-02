defmodule Kora.Accounts.User do
  @moduledoc "A member of one community."
  use Ecto.Schema
  import Ecto.Changeset
  use Gettext, backend: KoraWeb.Gettext

  alias Kora.Messaging.Emojis

  # Ecto passe `count: max` : translate_error/1 le traduit par dngettext.
  @max_chars elem(
               dngettext_noop(
                 "errors",
                 "%{count} caractères au plus.",
                 "%{count} caractères au plus."
               ),
               0
             )

  schema "users" do
    belongs_to :account, Kora.Accounts.Account
    field :name, :string
    field :external_id, :string
    field :locale, :string, default: "fr"
    # La langue de l'interface (D033), donnée par l'hôte ; `locale` (D011) ne
    # choisit que la traduction des noms de salons.
    field :lang, :string, default: "fr"
    field :country, :string
    field :digest_sent_at, :utc_datetime_usec
    field :bio, :string
    # Combien de biens la personne montre, si elle l'a choisi côté Patrimoware.
    field :properties_count, :integer
    field :avatar_key, :string
    field :avatar_version, :string
    field :email_address, :string
    field :role, :string, default: "member"
    field :notify_by_email, :boolean, default: true
    field :active, :boolean, default: true
    field :last_authenticated_at, :utc_datetime
    # Messages privés (D030) : faux, seuls l'équipe et le concierge écrivent.
    field :accepts_direct_messages, :boolean, default: true
    field :welcomed_at, :utc_datetime_usec
    # Le teint des émojis de personnes et de mains (D037) : `none`, `medium`,
    # `medium_dark`, `dark` ; vide, celui de l'instance.
    field :skin_tone, :string
    # La pastille de statut donnée par l'hôte (D039), relue à chaque entrée :
    # `organizer` ou `ambassador`, et le texte de son infobulle.
    field :host_badge_kind, :string
    field :host_badge_label, :string
    # L'initiale dessinée par l'hôte pour qui n'a pas de photo (D040) :
    # `letter`, `bg`, `fg`, `pattern`, déjà validés ; vide, les initiales de Kora.
    field :host_monogram, :map
    # Le nom court donné par l'hôte (D042), celui des mentions : « @Awa ».
    # Vide, la mention reprend `name`.
    field :short_name, :string
    timestamps(type: :utc_datetime)
  end

  @doc "What a newcomer types on the join page."
  def registration_changeset(user, attrs) do
    user
    |> cast(attrs, [:name, :email_address])
    |> normaliser()
    |> validate_required([:name, :email_address],
      message: dgettext_noop("errors", "Ce champ est nécessaire.")
    )
    |> validate_length(:name, max: 80, message: @max_chars)
    |> validate_length(:email_address, max: 160, message: @max_chars)
    |> validate_format(:email_address, ~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/,
      message: dgettext_noop("errors", "Cette adresse ne semble pas complète.")
    )
    |> unique_constraint([:account_id, :email_address])
  end

  def settings_changeset(user, attrs) do
    user
    |> cast(attrs, [:name, :notify_by_email, :accepts_direct_messages, :skin_tone])
    |> normaliser()
    |> validate_inclusion(:skin_tone, Emojis.tones())
    |> validate_required([:name], message: dgettext_noop("errors", "Ce champ est nécessaire."))
    |> validate_length(:name, max: 80, message: @max_chars)
  end

  def admin?(%__MODULE__{role: "administrator"}), do: true
  def admin?(_), do: false

  defp normaliser(changeset) do
    changeset
    |> update_change(:name, &String.trim/1)
    |> update_change(:email_address, &(&1 |> String.trim() |> String.downcase()))
  end
end
