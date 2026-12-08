defmodule KirbsWeb.NotificationsLive.Index do
  @moduledoc """
  Admin: every notification the app sent (or stopped), newest first. Top: one card per category
  with its last 24h / 7 days counts and the on/off switch. Failed and blocked rows can be retried.
  """
  use KirbsWeb, :live_view

  alias Kirbs.Notifications.Categories
  alias Kirbs.Resources.Notification

  @statuses [:queued, :sent, :failed, :blocked]

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Notifications")
     |> assign(:category, nil)
     |> assign(:status, nil)
     |> assign_summary()
     |> stream(:notifications, [])}
  end

  def handle_params(params, _uri, socket) do
    category = pick(params["category"], Categories.all())
    status = pick(params["status"], @statuses)

    {:noreply,
     socket
     |> assign(:category, category)
     |> assign(:status, status)
     |> stream(:notifications, Notification.list_recent!(category, status), reset: true)}
  end

  def handle_event("toggle_category", %{"category" => value}, socket) do
    category = pick(value, Categories.all())
    {:ok, _} = Categories.set_paused(category, !Categories.paused?(category))
    {:noreply, assign_summary(socket)}
  end

  def handle_event("retry", %{"id" => id}, socket) do
    with {:ok, notification} <- Ash.get(Notification, id),
         {:ok, _} <- Notification.retry(notification) do
      {:noreply,
       socket
       |> put_flash(:info, "Queued again")
       |> stream_insert(:notifications, Ash.get!(Notification, id, load: [:order]))
       |> assign_summary()}
    else
      {:error, error} -> {:noreply, put_flash(socket, :error, Exception.message(error))}
    end
  end

  defp pick(value, allowed), do: Enum.find(allowed, &(to_string(&1) == value))

  defp assign_summary(socket) do
    now = DateTime.utc_now()
    week = Notification.list_since!(DateTime.add(now, -7, :day))
    day_ago = DateTime.add(now, -1, :day)

    summary =
      Enum.map(Categories.all(), fn category ->
        rows = Enum.filter(week, &(&1.category == category))
        today = Enum.filter(rows, &(DateTime.compare(&1.created_at, day_ago) == :gt))

        %{
          category: category,
          paused?: Categories.paused?(category),
          day: Enum.frequencies_by(today, & &1.status),
          week_sent: Enum.count(rows, &(&1.status == :sent))
        }
      end)

    assign(socket, :summary, summary)
  end

  defp filter_path(category, status) do
    params = [category: category, status: status] |> Enum.reject(fn {_k, v} -> is_nil(v) end)
    ~p"/notifications?#{params}"
  end

  defp badge_class(:queued), do: "badge-ghost"
  defp badge_class(:sent), do: "badge-success"
  defp badge_class(:failed), do: "badge-error"
  defp badge_class(:blocked), do: "badge-warning"

  defp format_time(nil), do: "-"

  defp format_time(%DateTime{} = dt),
    do: dt |> DateTime.shift_zone!("Europe/Tallinn") |> Calendar.strftime("%d.%m %H:%M")

  def render(assigns) do
    assigns = assign(assigns, :statuses, @statuses)

    ~H"""
    <div class="bg-base-300 min-h-screen">
      <div class="max-w-6xl mx-auto p-6">
        <h1 class="text-3xl font-bold mb-6">Notifications</h1>

        <div id="notification-categories" class="grid sm:grid-cols-2 lg:grid-cols-3 gap-4 mb-6">
          <div
            :for={row <- @summary}
            id={"category-#{row.category}"}
            class={[
              "card bg-base-100 shadow transition-opacity",
              row.paused? && "opacity-70 ring-2 ring-warning"
            ]}
          >
            <div class="card-body p-4 gap-2">
              <div class="flex items-start justify-between gap-2">
                <.link
                  patch={filter_path(row.category, @status)}
                  class="font-semibold link link-hover"
                >
                  {Categories.label(row.category)}
                </.link>
                <label class="flex items-center gap-2 text-xs cursor-pointer">
                  {if row.paused?, do: "off", else: "on"}
                  <input
                    id={"toggle-#{row.category}"}
                    type="checkbox"
                    class="toggle toggle-sm toggle-success"
                    checked={!row.paused?}
                    phx-click="toggle_category"
                    phx-value-category={row.category}
                    data-confirm={
                      if(row.paused?,
                        do: "Switch #{Categories.label(row.category)} back on?",
                        else:
                          "Switch off #{Categories.label(row.category)}? They'll be logged as blocked."
                      )
                    }
                  />
                </label>
              </div>
              <div class="text-sm flex flex-wrap gap-x-3 gap-y-1">
                <span class="text-base-content/60">24h</span>
                <span>{Map.get(row.day, :sent, 0)} sent</span>
                <span :if={Map.get(row.day, :queued, 0) > 0}>{row.day.queued} queued</span>
                <span :if={Map.get(row.day, :failed, 0) > 0} class="text-error">
                  {row.day.failed} failed
                </span>
                <span :if={Map.get(row.day, :blocked, 0) > 0} class="text-warning">
                  {row.day.blocked} blocked
                </span>
              </div>
              <div class="text-xs text-base-content/60">{row.week_sent} sent in 7 days</div>
            </div>
          </div>
        </div>

        <div class="flex flex-wrap gap-3 mb-4">
          <div role="tablist" id="category-filters" class="tabs tabs-boxed w-fit">
            <.link
              id="category-all"
              role="tab"
              patch={filter_path(nil, @status)}
              class={["tab", is_nil(@category) && "tab-active"]}
            >
              All
            </.link>
            <.link
              :for={category <- Kirbs.Notifications.Categories.all()}
              id={"category-filter-#{category}"}
              role="tab"
              patch={filter_path(category, @status)}
              class={["tab", @category == category && "tab-active"]}
            >
              {category}
            </.link>
          </div>
          <div role="tablist" id="status-filters" class="tabs tabs-boxed w-fit">
            <.link
              id="status-all"
              role="tab"
              patch={filter_path(@category, nil)}
              class={["tab", is_nil(@status) && "tab-active"]}
            >
              Any status
            </.link>
            <.link
              :for={status <- @statuses}
              id={"status-filter-#{status}"}
              role="tab"
              patch={filter_path(@category, status)}
              class={["tab", @status == status && "tab-active"]}
            >
              {status}
            </.link>
          </div>
        </div>

        <div class="card bg-base-100 shadow-xl">
          <div class="card-body overflow-x-auto p-0">
            <table class="table">
              <thead>
                <tr>
                  <th>When</th>
                  <th>Category</th>
                  <th>To</th>
                  <th>Subject</th>
                  <th>Status</th>
                  <th></th>
                </tr>
              </thead>
              <tbody id="notifications" phx-update="stream">
                <tr id="notifications-empty" class="hidden only:table-row">
                  <td colspan="6" class="text-center text-base-content/60 py-8">
                    Nothing sent yet
                  </td>
                </tr>
                <tr :for={{dom_id, n} <- @streams.notifications} id={dom_id} class="align-top">
                  <td class="whitespace-nowrap text-sm">
                    {format_time(n.created_at)}
                    <div :if={n.sent_at} class="text-xs text-base-content/60">
                      sent {format_time(n.sent_at)}
                    </div>
                  </td>
                  <td class="text-sm">{Categories.label(n.category)}</td>
                  <td class="text-sm">
                    <div>{n.recipient_name}</div>
                    <div class="text-xs text-base-content/60">{n.recipient}</div>
                  </td>
                  <td class="text-sm max-w-md">
                    <details>
                      <summary class="cursor-pointer hover:text-primary transition-colors">
                        {n.subject}
                      </summary>
                      <pre class="whitespace-pre-wrap text-xs bg-base-200 p-2 rounded mt-1">{n.text_body || n.html_body}</pre>
                    </details>
                    <.link
                      :if={n.order}
                      navigate={~p"/orders/#{n.order_id}"}
                      class="text-xs link link-hover font-mono"
                    >
                      {n.order.reference}
                    </.link>
                  </td>
                  <td class="text-sm">
                    <span class={["badge", badge_class(n.status)]}>{n.status}</span>
                    <div :if={n.blocked_reason} class="text-xs text-warning mt-1">
                      {n.blocked_reason}
                    </div>
                    <div :if={n.error} class="text-xs text-error mt-1 max-w-48 break-words">
                      {n.error}
                    </div>
                    <div :if={n.attempts > 1} class="text-xs text-base-content/60">
                      {n.attempts} attempts
                    </div>
                  </td>
                  <td class="text-right">
                    <button
                      :if={n.status in [:failed, :blocked]}
                      id={"retry-#{n.id}"}
                      phx-click="retry"
                      phx-value-id={n.id}
                      phx-disable-with="…"
                      data-confirm={"Send \"#{n.subject}\" to #{n.recipient} again?"}
                      class="btn btn-outline btn-xs"
                    >
                      Retry
                    </button>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
      </div>
    </div>
    """
  end
end
