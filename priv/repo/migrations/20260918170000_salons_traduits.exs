defmodule Kora.Repo.Migrations.SalonsTraduits do
  use Ecto.Migration

  # A room reads in the member's language (D011).
  def change do
    alter table(:users) do
      add :locale, :string, null: false, default: "fr"
    end

    alter table(:rooms) do
      # %{"de" => %{"name" => "...", "description" => "..."}}; the base
      # name and description are the community's default language.
      add :translations, :map, null: false, default: %{}
    end
  end
end
