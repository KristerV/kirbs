defmodule Kirbs.Resources.Image do
  use Ash.Resource,
    domain: Kirbs,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "images"
    repo Kirbs.Repo

    references do
      reference :item, index?: true
      reference :bag, index?: true
    end
  end

  code_interface do
    define :get, args: [:id]
    define :get_public, args: [:id]
    define :list
    define :get_uncompressed, args: [:limit]
    define :create
    define :update
    define :destroy
  end

  actions do
    default_accept [:path, :order, :bag_id, :item_id, :is_label, :compressed]

    defaults [:read, :destroy]

    create :create do
      accept [:path, :order, :bag_id, :item_id, :is_label]
    end

    update :update do
      accept [:path, :order, :bag_id, :item_id, :is_label, :compressed]
    end

    read :get do
      get_by [:id]
    end

    read :list

    # Public shop images: item photos (not labels) of published items only.
    read :get_public do
      get? true
      argument :id, :uuid, allow_nil?: false

      filter expr(
               id == ^arg(:id) and is_label == false and exists(item, not is_nil(published_at))
             )
    end

    read :get_uncompressed do
      argument :limit, :integer do
        allow_nil? false
      end

      prepare build(limit: arg(:limit))
      filter expr(compressed == false and exists(item.yaga_listing, status == :listed))
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :path, :string do
      allow_nil? false
    end

    attribute :order, :integer do
      allow_nil? false
      default 0
    end

    attribute :is_label, :boolean do
      allow_nil? false
      default false
    end

    attribute :compressed, :boolean do
      allow_nil? false
      default false
    end

    create_timestamp :created_at
  end

  relationships do
    belongs_to :bag, Kirbs.Resources.Bag do
      allow_nil? true
    end

    belongs_to :item, Kirbs.Resources.Item do
      allow_nil? true
    end
  end
end
