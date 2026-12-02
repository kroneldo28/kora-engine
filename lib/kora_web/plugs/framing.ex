defmodule KoraWeb.Plugs.Framing do
  @moduledoc """
  Lets the host application show the community inside its own pages (D010).

  Phoenix answers `x-frame-options: SAMEORIGIN` by default. When
  `:frame_ancestors` lists origins (`KORA_FRAME_ANCESTORS`), that header gives
  way to `content-security-policy: frame-ancestors`, which names exactly who
  may frame the community. Nobody else can: clickjacking stays closed.
  """
  import Plug.Conn

  @behaviour Plug

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    case Application.get_env(:kora, :frame_ancestors, []) do
      [] ->
        conn

      origins ->
        policy = "base-uri 'self'; frame-ancestors 'self' " <> Enum.join(origins, " ") <> ";"

        conn
        |> delete_resp_header("x-frame-options")
        |> put_resp_header("content-security-policy", policy)
    end
  end
end
