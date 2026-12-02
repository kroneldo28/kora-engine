defmodule KoraWeb.AttachmentController do
  @moduledoc "Serves an image to the members of its room, and to no one else."
  use KoraWeb, :controller

  alias Kora.{Messaging, Uploads}

  def show(conn, %{"id" => id}) do
    with {id, ""} <- Integer.parse(id),
         %{} = attachment <- Messaging.get_attachment(conn.assigns.current_user, id),
         path = Uploads.path(attachment.storage_key),
         true <- File.exists?(path) do
      conn
      |> put_resp_content_type(attachment.content_type, nil)
      |> put_resp_header("x-content-type-options", "nosniff")
      |> put_resp_header("content-security-policy", "default-src 'none'")
      |> put_resp_header("cache-control", "private, max-age=31536000, immutable")
      |> send_file(200, path)
    else
      _ -> conn |> put_status(:not_found) |> text(gettext("Image introuvable."))
    end
  end
end
