defmodule Kora.SentryClient do
  @moduledoc """
  Sentry's HTTP client, on Finch (already here for e-mail).

  Sentry 10 ships a hackney client only, and hackney 1.x carries known
  vulnerabilities with no fixed 1.x release (18 September 2026). This module
  lets hackney go.
  """
  @behaviour Sentry.HTTPClient

  @impl true
  def child_spec do
    Supervisor.child_spec({Finch, name: __MODULE__}, id: __MODULE__)
  end

  @impl true
  def post(url, headers, body) do
    request = Finch.build(:post, url, headers, body)

    case Finch.request(request, __MODULE__) do
      {:ok, %Finch.Response{status: status, headers: headers, body: body}} ->
        {:ok, status, headers, body}

      {:error, error} ->
        {:error, error}
    end
  end
end
