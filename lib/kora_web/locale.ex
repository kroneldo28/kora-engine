defmodule KoraWeb.Locale do
  @moduledoc """
  Puts the member's language on a request (plug) and on a LiveView (on_mount),
  D033. Without a member — the sign-in pages, a refused pass — French.
  """
  @behaviour Plug

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, _opts) do
    Kora.Locale.put(Kora.Locale.of(conn.assigns[:current_user]))
    conn
  end

  def on_mount(:default, _params, _session, socket) do
    Kora.Locale.put(Kora.Locale.of(socket.assigns[:current_user]))
    {:cont, socket}
  end
end
