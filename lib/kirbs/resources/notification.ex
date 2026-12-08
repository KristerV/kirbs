defmodule Kirbs.Resources.Notification do
  @moduledoc """
  Every outgoing notification (email), and the source of truth for what was sent.

  `enqueue` writes the row and its delivery job in one transaction:

    * duplicates bounce on the unique `dedupe_key` (e.g. `order_paid:<order id>`): the existing
      row comes back with `upsert_skipped` metadata and nothing new is queued
    * flood gates read the recent rows (`Changes.ApplyFloodGates`); a stopped notification is
      still logged, as `blocked` with the reason

  Status: queued -> sent | failed (retried by the job) | blocked.
  Delivery: `Kirbs.Jobs.DeliverNotificationJob` -> `Kirbs.Services.Notifications.DeliverNotification`.
  """
  use Ash.Resource,
    domain: Kirbs,
    data_layer: AshPostgres.DataLayer

  alias Kirbs.Resources.Notification.Changes

  postgres do
    table "notifications"
    repo Kirbs.Repo

    references do
      reference :order, on_delete: :nilify
    end

    custom_indexes do
      index [:created_at]
      index [:recipient, :created_at]
      index [:category, :created_at]
      index [:order_id]
    end
  end

  code_interface do
    define :enqueue
    define :mark_sent, args: [:provider_id]
    define :mark_failed, args: [:error]
    define :block, args: [:reason]
    define :retry
    define :list_recent, args: [{:optional, :category}, {:optional, :status}]
    define :list_since, args: [:since]
    define :list_for_order, args: [:order_id]
    define :count_recent_for_recipient, args: [:recipient, :since]
    define :count_recent_for_category, args: [:category, :since]
  end

  actions do
    default_accept [
      :category,
      :recipient,
      :recipient_name,
      :reply_to_email,
      :reply_to_name,
      :subject,
      :text_body,
      :html_body,
      :dedupe_key,
      :order_id
    ]

    defaults [:read]

    create :enqueue do
      upsert? true
      upsert_identity :unique_dedupe_key
      upsert_condition expr(false)
      return_skipped_upsert? true

      change Changes.ApplyFloodGates
      change Changes.EnqueueDelivery
    end

    update :mark_sent do
      require_atomic? false
      accept []
      argument :provider_id, :string

      change set_attribute(:status, :sent)
      change set_attribute(:provider_id, arg(:provider_id))
      change set_attribute(:sent_at, &DateTime.utc_now/0)
      change set_attribute(:error, nil)
      change atomic_update(:attempts, expr(attempts + 1))
    end

    update :mark_failed do
      require_atomic? false
      accept []
      argument :error, :string, allow_nil?: false

      change set_attribute(:status, :failed)
      change set_attribute(:error, arg(:error))
      change atomic_update(:attempts, expr(attempts + 1))
    end

    update :block do
      require_atomic? false
      accept []
      argument :reason, :string, allow_nil?: false

      change set_attribute(:status, :blocked)
      change set_attribute(:blocked_reason, arg(:reason))
    end

    # Admin: send a failed or blocked notification again, past the flood gates.
    update :retry do
      require_atomic? false
      accept []

      validate attribute_in(:status, [:failed, :blocked]), message: "only failed or blocked"

      change set_attribute(:status, :queued)
      change set_attribute(:blocked_reason, nil)
      change Changes.EnqueueDelivery
    end

    read :list_recent do
      argument :category, :atom
      argument :status, :atom

      filter expr(is_nil(^arg(:category)) or category == ^arg(:category))
      filter expr(is_nil(^arg(:status)) or status == ^arg(:status))
      prepare build(sort: [created_at: :desc], limit: 300, load: [:order])
    end

    read :list_since do
      argument :since, :utc_datetime_usec, allow_nil?: false
      filter expr(created_at >= ^arg(:since))
    end

    read :list_for_order do
      argument :order_id, :uuid, allow_nil?: false
      filter expr(order_id == ^arg(:order_id))
      prepare build(sort: [created_at: :asc])
    end

    # Flood gate counts: blocked rows are not sends, so they don't count.
    read :recent_sends_for_recipient do
      argument :recipient, :string, allow_nil?: false
      argument :since, :utc_datetime_usec, allow_nil?: false

      filter expr(
               recipient == ^arg(:recipient) and created_at >= ^arg(:since) and
                 status != :blocked
             )
    end

    read :recent_sends_for_category do
      argument :category, :atom, allow_nil?: false
      argument :since, :utc_datetime_usec, allow_nil?: false

      filter expr(
               category == ^arg(:category) and created_at >= ^arg(:since) and status != :blocked
             )
    end

    action :count_recent_for_recipient, :integer do
      argument :recipient, :string, allow_nil?: false
      argument :since, :utc_datetime_usec, allow_nil?: false
      run fn input, _context -> count(:recent_sends_for_recipient, input.arguments) end
    end

    action :count_recent_for_category, :integer do
      argument :category, :atom, allow_nil?: false
      argument :since, :utc_datetime_usec, allow_nil?: false
      run fn input, _context -> count(:recent_sends_for_category, input.arguments) end
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :category, :atom do
      allow_nil? false
      public? true
      constraints one_of: Kirbs.Notifications.Categories.all()
    end

    attribute :status, :atom do
      allow_nil? false
      public? true
      default :queued
      constraints one_of: [:queued, :sent, :failed, :blocked]
    end

    attribute :recipient, :string, allow_nil?: false, public?: true
    attribute :recipient_name, :string, public?: true
    attribute :reply_to_email, :string, public?: true
    attribute :reply_to_name, :string, public?: true
    attribute :subject, :string, allow_nil?: false, public?: true
    attribute :text_body, :string, public?: true
    attribute :html_body, :string, public?: true
    attribute :dedupe_key, :string, public?: true
    attribute :blocked_reason, :string, public?: true
    attribute :provider_id, :string, public?: true
    attribute :error, :string, public?: true
    attribute :attempts, :integer, allow_nil?: false, default: 0, public?: true
    attribute :sent_at, :utc_datetime_usec, public?: true

    create_timestamp :created_at
    update_timestamp :updated_at
  end

  relationships do
    belongs_to :order, Kirbs.Resources.Order, allow_nil?: true, public?: true
  end

  identities do
    # Postgres lets any number of rows have no key (NULLs never conflict).
    identity :unique_dedupe_key, [:dedupe_key]
  end

  @doc false
  def count(read_action, arguments) do
    __MODULE__ |> Ash.Query.for_read(read_action, arguments) |> Ash.count()
  end
end
