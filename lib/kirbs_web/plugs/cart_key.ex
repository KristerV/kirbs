defmodule KirbsWeb.Plugs.CartKey do
  @moduledoc """
  Gives every browser a random cart key in the session, so its cart (the pending Order with
  that `cart_key`) survives navigation and reloads. Read in LiveViews by `KirbsWeb.LiveCart`.
  """
  import Plug.Conn

  @key "cart_key"

  def session_key, do: @key

  def init(opts), do: opts

  def call(conn, _opts) do
    case get_session(conn, @key) do
      key when is_binary(key) ->
        conn

      _ ->
        put_session(conn, @key, Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false))
    end
  end
end
