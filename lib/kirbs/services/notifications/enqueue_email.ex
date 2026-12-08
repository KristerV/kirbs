defmodule Kirbs.Services.Notifications.EnqueueEmail do
  @moduledoc """
  Queues a built `Swoosh.Email` as a `Notification` (the only way the app sends email). The
  sender is set at delivery from `:shop_mail, :from`, so the email's own `from` is ignored.

  Options: `dedupe_key` (same key twice = sent once), `order_id`.
  Returns `{:ok, notification}`; for a duplicate that's the existing row.
  """
  alias Kirbs.Resources.Notification

  def run(%Swoosh.Email{} = email, category, opts \\ []) do
    with {:ok, attrs} <- attributes(email, category, opts),
         {:ok, notification} <- Notification.enqueue(attrs) do
      {:ok, notification}
    end
  end

  defp attributes(%Swoosh.Email{to: [{name, address} | _]} = email, category, opts) do
    {reply_name, reply_address} = reply_to(email.reply_to)

    {:ok,
     %{
       category: category,
       recipient: address,
       recipient_name: blank_to_nil(name),
       reply_to_email: reply_address,
       reply_to_name: blank_to_nil(reply_name),
       subject: email.subject,
       text_body: email.text_body,
       html_body: email.html_body,
       dedupe_key: opts[:dedupe_key],
       order_id: opts[:order_id]
     }}
  end

  defp attributes(_email, _category, _opts), do: {:error, :no_recipient}

  defp reply_to({name, address}), do: {name, address}
  defp reply_to(address) when is_binary(address), do: {nil, address}
  defp reply_to(nil), do: {nil, nil}

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value
end
