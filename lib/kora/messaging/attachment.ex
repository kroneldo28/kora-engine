defmodule Kora.Messaging.Attachment do
  @moduledoc "An image joined to a message. The file lives under the uploads directory."
  use Ecto.Schema

  @content_types %{
    ".jpg" => "image/jpeg",
    ".jpeg" => "image/jpeg",
    ".png" => "image/png",
    ".webp" => "image/webp",
    ".gif" => "image/gif"
  }

  schema "attachments" do
    belongs_to :message, Kora.Messaging.Message
    field :storage_key, :string
    field :filename, :string
    field :content_type, :string
    field :byte_size, :integer
    timestamps(type: :utc_datetime, updated_at: false)
  end

  def extensions, do: Map.keys(@content_types)

  @doc "The content type follows the extension we accept, never what the browser claims."
  def content_type_for(filename) do
    Map.fetch(@content_types, filename |> Path.extname() |> String.downcase())
  end
end
