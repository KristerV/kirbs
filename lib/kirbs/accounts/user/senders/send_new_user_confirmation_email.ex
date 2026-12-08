defmodule Kirbs.Accounts.User.Senders.SendNewUserConfirmationEmail do
  @moduledoc """
  Sends an email for a new user to confirm their email address.
  """

  use AshAuthentication.Sender
  use KirbsWeb, :verified_routes

  import Swoosh.Email

  alias Kirbs.Services.Notifications.EnqueueEmail

  @impl true
  def send(user, token, _) do
    new()
    |> to(to_string(user.email))
    |> subject("Confirm your email address")
    |> html_body(body(token: token))
    |> EnqueueEmail.run(:account_confirm)
  end

  defp body(params) do
    url = url(~p"/confirm_new_user/#{params[:token]}")

    """
    <p>Click this link to confirm your email:</p>
    <p><a href="#{url}">#{url}</a></p>
    """
  end
end
