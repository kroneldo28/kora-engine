defmodule KoraWeb.Plugs.TenantResolver do
  @moduledoc """
  Extracts the tenant slug from the request host.

  Sets two assigns on the conn:
  - `tenant_slug` - the subdomain string (e.g. "mycommunity") or nil
  - `platform?` - true if this is a platform request (no tenant)

  A deployment that serves a single community sets `:default_account_slug`
  (`KORA_ACCOUNT` in production): every host then resolves to it. That is the
  case of club.patrimoware.com (D009).

  For local dev, use `lvh.me:4000` which resolves to 127.0.0.1
  and supports subdomains (e.g. `test.lvh.me:4000`).
  """
  import Plug.Conn

  @behaviour Plug

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    case Application.get_env(:kora, :default_account_slug) do
      slug when is_binary(slug) and slug != "" -> mark_tenant(conn, slug)
      _ -> resolve_from_host(conn)
    end
  end

  defp resolve_from_host(conn) do
    root_domain = Application.get_env(:kora, :root_domain, "lvh.me")
    host = conn.host

    cond do
      host == root_domain ->
        mark_platform(conn)

      String.ends_with?(host, "." <> root_domain) ->
        subdomain = String.replace_suffix(host, "." <> root_domain, "")

        if subdomain in ["", "www"] do
          mark_platform(conn)
        else
          mark_tenant(conn, subdomain)
        end

      true ->
        # localhost, or a custom domain (future: DB lookup)
        mark_platform(conn)
    end
  end

  defp mark_tenant(conn, slug) do
    conn
    |> assign(:tenant_slug, slug)
    |> assign(:platform?, false)
  end

  defp mark_platform(conn) do
    conn
    |> assign(:tenant_slug, nil)
    |> assign(:platform?, true)
  end
end
