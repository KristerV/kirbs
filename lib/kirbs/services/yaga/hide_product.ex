defmodule Kirbs.Services.Yaga.HideProduct do
  @moduledoc """
  Hides a product on Yaga (seller's "Peida" button): `PATCH /api/product/:id` with
  `status: "not-visible"`. Reversible from Yaga ("Näita" sets it back to `published`).

  Endpoint taken from Yaga's web client (product page `hide` handler).
  Returns `{:ok, yaga_id}`.
  """

  alias Kirbs.Services.Yaga.Auth

  @base_url "https://www.yaga.ee"

  def run(yaga_id) do
    with {:ok, jwt} <- Auth.run(),
         {:ok, _product} <- hide(jwt, yaga_id) do
      {:ok, yaga_id}
    end
  end

  defp hide(jwt, yaga_id) do
    headers = [
      {"authorization", "Bearer #{jwt}"},
      {"content-type", "application/json"},
      {"x-country", "EE"},
      {"x-language", "et"}
    ]

    opts =
      [json: %{status: "not-visible"}, headers: headers, retry: false] ++
        Application.get_env(:kirbs, :yaga_req_options, [])

    case Req.patch("#{@base_url}/api/product/#{yaga_id}", opts) do
      {:ok, %{status: 200, body: %{"status" => "success", "data" => data}}} ->
        {:ok, data}

      {:ok, %{status: status, body: body}} ->
        {:error, "Failed to hide Yaga product #{yaga_id}: HTTP #{status} - #{inspect(body)}"}

      {:error, error} ->
        {:error, "Network error hiding Yaga product #{yaga_id}: #{inspect(error)}"}
    end
  end
end
