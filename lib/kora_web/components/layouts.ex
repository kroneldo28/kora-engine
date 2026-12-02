defmodule KoraWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use KoraWeb, :html

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  @doc """
  Renders your app layout.

  This function is typically invoked from every template,
  and it often contains your application menu, sidebar,
  or similar.

  ## Examples

      <Layouts.app flash={@flash}>
        <h1>Content</h1>
      </Layouts.app>

  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://hexdocs.pm/phoenix/scopes.html)"

  slot :inner_block, required: true

  def app(assigns) do
    ~H"""
    <header class="navbar px-4 sm:px-6 lg:px-8">
      <div class="flex-1">
        <a href="/" class="flex-1 flex w-fit items-center gap-2">
          <img src={~p"/images/logo.svg"} width="36" />
          <span class="text-sm font-semibold">v{Application.spec(:phoenix, :vsn)}</span>
        </a>
      </div>
      <div class="flex-none">
        <ul class="flex flex-column px-1 space-x-4 items-center">
          <li>
            <a href="https://phoenixframework.org/" class="btn btn-ghost">Website</a>
          </li>
          <li>
            <a href="https://github.com/phoenixframework/phoenix" class="btn btn-ghost">GitHub</a>
          </li>
          <li>
            <.theme_toggle />
          </li>
          <li>
            <a href="https://hexdocs.pm/phoenix/overview.html" class="btn btn-primary">
              Get Started <span aria-hidden="true">&rarr;</span>
            </a>
          </li>
        </ul>
      </div>
    </header>

    <main class="px-4 py-20 sm:px-6 lg:px-8">
      <div class="mx-auto max-w-2xl space-y-4">
        {render_slot(@inner_block)}
      </div>
    </main>

    <.flash_group flash={@flash} />
    """
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title={gettext("Connexion perdue")}
        phx-disconnected={show(".phx-client-error #client-error") |> JS.remove_attribute("hidden")}
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Reconnexion en cours")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Un problème est survenu")}
        phx-disconnected={show(".phx-server-error #server-error") |> JS.remove_attribute("hidden")}
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Reconnexion en cours")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  Renders the marketing layout for the platform (landing page, pricing, about).
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :inner_content, :any, doc: "the inner content rendered by the controller"
  slot :inner_block

  def marketing(assigns) do
    ~H"""
    <%!-- Marketing Navbar --%>
    <header class="navbar bg-base-100/80 backdrop-blur-md sticky top-0 z-50 border-b border-base-200 px-4 sm:px-6 lg:px-8">
      <div class="navbar-start">
        <a href="/" class="flex items-center gap-2">
          <img src={~p"/images/logo.svg"} class="h-8 w-8" alt="Kora" />
          <span class="font-heading text-xl font-bold text-primary">Kora</span>
        </a>
      </div>
      <div class="navbar-center hidden lg:flex">
        <ul class="menu menu-horizontal px-1 font-body text-sm">
          <li><a href="/#features">Features</a></li>
          <li><a href="/#how-it-works">How it works</a></li>
          <li><a href="/pricing">Pricing</a></li>
          <li><a href="/about">About</a></li>
        </ul>
      </div>
      <div class="navbar-end gap-2">
        <.theme_toggle />
        <a href="#" class="btn btn-primary btn-sm lg:btn-md hidden sm:inline-flex">Get Started</a>
        <%!-- Mobile menu --%>
        <div class="dropdown dropdown-end lg:hidden">
          <div tabindex="0" role="button" class="btn btn-ghost btn-sm">
            <.icon name="hero-bars-3" class="size-5" />
          </div>
          <ul
            tabindex="0"
            class="menu dropdown-content mt-3 z-[1] p-2 shadow bg-base-100 rounded-box w-52"
          >
            <li><a href="/#features">Features</a></li>
            <li><a href="/#how-it-works">How it works</a></li>
            <li><a href="/pricing">Pricing</a></li>
            <li><a href="/about">About</a></li>
            <li class="mt-2"><a href="#" class="btn btn-primary btn-sm">Get Started</a></li>
          </ul>
        </div>
      </div>
    </header>

    <main>
      {@inner_content}
    </main>

    <%!-- Footer --%>
    <footer class="bg-base-200 border-t border-base-300">
      <div class="max-w-7xl mx-auto px-4 sm:px-6 lg:px-8 py-12">
        <div class="flex flex-col md:flex-row justify-between items-center gap-6">
          <div class="flex items-center gap-2">
            <img src={~p"/images/logo.svg"} class="h-8 w-8" alt="Kora" />
            <span class="font-heading text-lg font-bold text-primary">Kora</span>
          </div>
          <nav class="flex gap-6 text-sm font-body text-base-content/70">
            <a href="/#features" class="hover:text-base-content">Features</a>
            <a href="/pricing" class="hover:text-base-content">Pricing</a>
            <a href="/about" class="hover:text-base-content">About</a>
          </nav>
          <p class="text-sm text-base-content/50">
            &copy; {DateTime.utc_now().year} Kora. All rights reserved.
          </p>
        </div>
      </div>
    </footer>

    <.flash_group flash={@flash} />
    """
  end

  @doc """
  Provides dark vs light theme toggle based on themes defined in app.css.

  See <head> in root.html.heex which applies the theme before page load.
  """
  def theme_toggle(assigns) do
    ~H"""
    <div class="card relative flex flex-row items-center border-2 border-base-300 bg-base-300 rounded-full">
      <div class="absolute w-1/3 h-full rounded-full border-1 border-base-200 bg-base-100 brightness-200 left-0 [[data-theme=light]_&]:left-1/3 [[data-theme=dark]_&]:left-2/3 transition-[left]" />

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="system"
      >
        <.icon name="hero-computer-desktop-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="light"
      >
        <.icon name="hero-sun-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="dark"
      >
        <.icon name="hero-moon-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>
    </div>
    """
  end

  ## Community (D009)

  @doc """
  The frame of the pages before signing in: the community's name, one card,
  and the legal links a German site owes its visitors.
  """
  attr :flash, :map, required: true
  attr :account, :map, required: true
  attr :title, :string, required: true
  slot :intro
  slot :inner_block, required: true

  def auth(assigns) do
    ~H"""
    <main class="min-h-dvh flex flex-col bg-base-200">
      <div class="flex-1 flex items-start sm:items-center justify-center px-4 py-10">
        <div class="w-full max-w-md">
          <p class="font-heading text-lg font-semibold text-primary mb-6">{@account.name}</p>
          <div class="rounded-box border border-base-300 bg-base-100 px-5 py-6 sm:px-7">
            <h1 class="font-heading text-2xl font-semibold text-base-content">{@title}</h1>
            <div :if={@intro != []} class="mt-2 text-base-content/80">{render_slot(@intro)}</div>
            <.inline_flash flash={@flash} />
            <div class="mt-5">{render_slot(@inner_block)}</div>
          </div>
        </div>
      </div>
      <.legal_footer />
    </main>
    """
  end

  @doc "Where a newcomer finds the invitation. Set per deployment (`KORA_JOIN_HINT`)."
  def join_hint,
    do:
      Application.get_env(:kora, :join_hint) ||
        gettext("Demandez le lien d'invitation à un administrateur.")

  @doc "Where « Retour » leads: the host application (`KORA_HOST_URL`), if any."
  def host_url, do: Application.get_env(:kora, :host_url)

  @doc "The application that hosts the community, for texts that send people back to it."
  def host_name, do: Application.get_env(:kora, :host_name) || gettext("l'application")

  @doc "Flash messages written in the page, where they are read, rather than in a toast."
  attr :flash, :map, required: true

  def inline_flash(assigns) do
    ~H"""
    <div
      :if={msg = Phoenix.Flash.get(@flash, :info)}
      role="status"
      class="mt-4 rounded-field border border-success/30 bg-success/10 px-3.5 py-3 text-sm"
    >
      {msg}
    </div>
    <div
      :if={msg = Phoenix.Flash.get(@flash, :error)}
      role="alert"
      class="mt-4 rounded-field border border-error/30 bg-error/10 px-3.5 py-3 text-sm"
    >
      <span class="font-semibold">{gettext("Attention :")} </span>{msg}
    </div>
    """
  end

  def legal_footer(assigns) do
    assigns = assign(assigns, :legal, Application.get_env(:kora, :legal, []))

    ~H"""
    <footer :if={@legal != []} class="px-4 py-5 text-center text-xs text-base-content/70">
      <a :if={@legal[:impressum]} href={@legal[:impressum]} class="underline hover:text-base-content">
        Impressum
      </a>
      <span :if={@legal[:impressum] && @legal[:datenschutz]} aria-hidden="true"> · </span>
      <a
        :if={@legal[:datenschutz]}
        href={@legal[:datenschutz]}
        class="underline hover:text-base-content"
      >
        Datenschutz
      </a>
    </footer>
    """
  end

  @doc "The layout of the signed-in pages: the LiveView draws its own frame."
  attr :flash, :map, required: true
  attr :inner_content, :any

  def community(assigns) do
    ~H"""
    {@inner_content}
    <div id="connexion" aria-live="polite">
      <div
        id="client-error"
        hidden
        phx-disconnected={show(".phx-client-error #client-error") |> JS.remove_attribute("hidden")}
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        class="fixed bottom-4 inset-x-4 sm:left-auto sm:w-96 z-50 rounded-field border border-warning/40 bg-base-100 px-3.5 py-3 text-sm"
      >
        <span class="font-semibold">{gettext("Connexion perdue.")}</span>
        {gettext("Nous réessayons ; vos messages non envoyés restent dans le champ.")}
      </div>
      <div
        id="server-error"
        hidden
        phx-disconnected={show(".phx-server-error #server-error") |> JS.remove_attribute("hidden")}
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        class="fixed bottom-4 inset-x-4 sm:left-auto sm:w-96 z-50 rounded-field border border-error/40 bg-base-100 px-3.5 py-3 text-sm"
      >
        <span class="font-semibold">{gettext("Un incident côté serveur.")}</span>
        {gettext("Nous réessayons dans un instant.")}
      </div>
    </div>
    """
  end
end
