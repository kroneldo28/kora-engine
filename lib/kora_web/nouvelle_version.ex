defmodule KoraWeb.NouvelleVersion do
  @moduledoc """
  Reloads a page that was opened before a delivery (D041).

  When the server restarts, an open LiveView reconnects on its own and renders
  the new templates — but its `<head>` still holds the old stylesheet. Classes
  that only exist in the new one are then missing: on 18 October, a private
  message's photo showed at full size in the Patrimoware club, because
  `size-7` was not in the stylesheet the phone had loaded.

  The stylesheet and script are tracked (`phx-track-static`); when they no
  longer match the delivered ones, the page reloads at the same address.
  """
  import Phoenix.LiveView

  def on_mount(:default, _params, _session, socket) do
    if connected?(socket) and static_changed?(socket) do
      # The address is only known in handle_params; reloading there keeps the
      # room the member had open.
      {:cont,
       attach_hook(socket, :nouvelle_version, :handle_params, fn _params, uri, socket ->
         {:halt, redirect(socket, external: uri)}
       end)}
    else
      {:cont, socket}
    end
  end
end
