defmodule Kirbs.Resources.OrderItem.Changes.RecordPackingEvent do
  @moduledoc """
  `OrderItem.mark_packed` / `unmark_packed`: appends a `:packing` OrderEvent to the item's order
  in the same transaction. Option `verb:` ("Packed" / "Unpacked").
  """
  use Ash.Resource.Change

  alias Kirbs.Resources.OrderEvent

  @impl true
  def change(changeset, opts, _context) do
    Ash.Changeset.after_action(changeset, fn changeset, order_item ->
      attrs = %{
        order_id: order_item.order_id,
        kind: :packing,
        source: Map.get(changeset.context, :event_source, :admin),
        summary: "#{Keyword.fetch!(opts, :verb)}: #{order_item.title}",
        payload: %{"item_id" => order_item.item_id}
      }

      case OrderEvent.record(attrs) do
        {:ok, _event} -> {:ok, order_item}
        {:error, error} -> {:error, error}
      end
    end)
  end
end
