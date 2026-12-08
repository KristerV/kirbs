defmodule Kirbs.Accounts.User.Senders.SendPasswordResetEmail do
  @moduledoc """
  Sends a password reset email
  """

  use AshAuthentication.Sender
  use KirbsWeb, :verified_routes

  import Swoosh.Email

  alias Kirbs.Services.Notifications.EnqueueEmail

  @impl true
  def send(user, token, _) do
    new()
    |> to(to_string(user.email))
    |> subject("Reset your password")
    |> html_body(body(token: token))
    |> EnqueueEmail.run(:password_reset)
  end

  defp body(params) do
    url = url(~p"/password-reset/#{params[:token]}")

    """
    <p>Click this link to reset your password:</p>
    <p><a href="#{url}">#{url}</a></p>
    """
  end
end
