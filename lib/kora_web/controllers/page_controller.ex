defmodule KoraWeb.PageController do
  use KoraWeb, :controller

  plug :put_layout, html: {KoraWeb.Layouts, :marketing}

  # In a community, the home is the rooms; the marketing page is the platform's.
  def home(%{assigns: %{platform?: false}} = conn, _params) do
    redirect(conn, to: ~p"/salons")
  end

  def home(conn, _params) do
    render(conn, :home)
  end

  def pricing(conn, _params) do
    render(conn, :pricing, page_title: "Pricing")
  end

  def about(conn, _params) do
    render(conn, :about, page_title: "About")
  end
end
