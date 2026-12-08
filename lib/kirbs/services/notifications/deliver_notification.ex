defmodule Kirbs.Services.Notifications.DeliverNotification do
  @moduledoc """
  Sends one notification row through the mailer and records the outcome on the row: `sent` with
  the provider's message id, or `failed` with the error (the job then retries). A row that is
  already sent or blocked is left alone; one whose category was switched off since it was queued
  gets blocked instead of sent.
  """
  import Swoosh.Email

  alias Kirbs.Mailer
  alias Kirbs.Notifications.Categories
  alias Kirbs.Resources.Notification

  def run(notification_id) do
    with {:ok, notification} <- Ash.get(Notification, notification_id),
         {:ok, notification} <- check_sendable(notification),
         {:ok, notification} <- deliver(notification) do
      {:ok, notification}
    end
  end

  defp check_sendable(%{status: status} = notification) when status in [:sent, :blocked],
    do: {:ok, notification}

  defp check_sendable(notification) do
    if Categories.paused?(notification.category) do
      Notification.block(notification, "category switched off")
    else
      {:ok, notification}
    end
  end

  defp deliver(%{status: status} = notification) when status in [:sent, :blocked],
    do: {:ok, notification}

  defp deliver(notification) do
    case notification |> to_email() |> Mailer.deliver() do
      {:ok, meta} ->
        Notification.mark_sent(notification, provider_id(meta))

      {:error, reason} ->
        {:ok, _} = Notification.mark_failed(notification, inspect(reason))
        {:error, reason}
    end
  end

  defp to_email(n) do
    new()
    |> to({n.recipient_name || "", n.recipient})
    |> from(sender())
    |> subject(n.subject)
    |> text_body(n.text_body)
    |> html_body(n.html_body)
    |> put_reply_to(n)
  end

  defp sender do
    :kirbs
    |> Application.get_env(:shop_mail, [])
    |> Keyword.get(:from, {"Kirbs", "no-reply@kirbs.ee"})
  end

  defp put_reply_to(email, %{reply_to_email: nil}), do: email
  defp put_reply_to(email, n), do: reply_to(email, {n.reply_to_name || "", n.reply_to_email})

  defp provider_id(%{id: id}) when is_binary(id), do: id
  defp provider_id(_meta), do: nil
end
