defmodule KoraWeb.AvatarController do
  @moduledoc "A member's photo, shown to the members of their community only (D015)."
  use KoraWeb, :controller

  alias Kora.{Messaging, Uploads}

  def show(conn, %{"id" => id}) do
    with {id, ""} <- Integer.parse(id),
         %{avatar_key: key} when is_binary(key) <-
           Messaging.get_member(conn.assigns.current_user, id),
         path = Uploads.path(key),
         true <- File.exists?(path) do
      conn
      |> put_resp_content_type(Uploads.content_type_of(key), nil)
      |> put_resp_header("x-content-type-options", "nosniff")
      |> put_resp_header("content-security-policy", "default-src 'none'")
      # The address carries the version: a new photo is a new address.
      |> put_resp_header("cache-control", "private, max-age=31536000, immutable")
      |> send_file(200, path)
    else
      _ -> conn |> put_status(:not_found) |> text(gettext("Photo introuvable."))
    end
  end
end
