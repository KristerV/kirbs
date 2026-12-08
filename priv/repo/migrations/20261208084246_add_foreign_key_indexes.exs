defmodule Kirbs.Repo.Migrations.AddForeignKeyIndexes do
  @moduledoc """
  Indexes the foreign keys of items and images (the constraints themselves are unchanged).

  Generated with `mix ash_postgres.generate_migrations`, trimmed to the index changes.
  """

  use Ecto.Migration

  def up do
    create index(:items, [:bag_id])
    create index(:items, [:category_id])
    create index(:images, [:bag_id])
    create index(:images, [:item_id])
  end

  def down do
    drop_if_exists index(:images, [:item_id])
    drop_if_exists index(:images, [:bag_id])
    drop_if_exists index(:items, [:category_id])
    drop_if_exists index(:items, [:bag_id])
  end
end
