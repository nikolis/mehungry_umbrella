defmodule MehungryWeb.NutritionistLive.ClientLabs do
  @moduledoc """
  Lab values on a client file (outside review D-2): fasting and 1-hour glucose,
  HbA1c, lipids, kidney markers and a few more, recorded by date in one fixed
  unit each and trended per marker (`Mehungry.Professionals.ClientLabs`).

  A LiveView using it to add and delete values (the client file):

    * calls `init/1` in mount (assigns `:lab_values` nil and the form);
    * calls `assign_labs/1` when the Record tab first opens (it needs
      `:current_user` and `:record` assigned);
    * renders `<.labs_panel values={@lab_values} … />`;
    * routes `"labs_" <> _` events to `handle_event/3`, which returns the socket.

  A read-only page (the printable record) renders the panel with `readonly`.
  Only the nutritionist sees the values: never the client, never a printout.
  """
  use MehungryWeb, :html

  import Phoenix.LiveView, only: [put_flash: 3]

  alias Phoenix.LiveView.JS

  alias Mehungry.Professionals
  alias Mehungry.Professionals.LabMarkers
  alias MehungryWeb.{DateFmt, LabLabels, LocalTime, MeasurementChart}

  @doc "The panel's starting state."
  def init(socket) do
    socket
    |> assign(:lab_values, nil)
    |> assign(:lab_adult_ranges?, false)
    |> assign(:lab_selected, nil)
    |> assign(:lab_errors, %{})
    |> assign(:lab_form, nil)
  end

  @doc "Reads the file's values into `:lab_values` ([] while there is no file)."
  def assign_labs(%{assigns: %{record: nil}} = socket) do
    socket
    |> assign(:lab_values, [])
    |> assign(:lab_adult_ranges?, false)
    |> ensure_form()
  end

  def assign_labs(socket) do
    %{current_user: %{id: professional_id}, record: record} = socket.assigns
    values = Professionals.list_client_lab_values(professional_id, record.id)

    socket
    |> assign(:lab_values, values)
    |> assign(:lab_adult_ranges?, Professionals.client_lab_adult_ranges?(record.id))
    |> assign(:lab_selected, selected(socket.assigns[:lab_selected], values))
    |> ensure_form()
  end

  # The marker shown with its trend: the one chosen, while it still has values,
  # else the one read most recently.
  defp selected(current, values) do
    markers = values |> Enum.map(& &1.marker) |> Enum.uniq()

    cond do
      current in markers -> current
      markers == [] -> nil
      true -> hd(markers)
    end
  end

  defp ensure_form(%{assigns: %{lab_form: nil}} = socket), do: reset_form(socket)
  defp ensure_form(socket), do: socket

  defp reset_form(socket) do
    today = socket.assigns |> Map.get(:tz) |> LocalTime.today() |> Date.to_iso8601()

    socket
    |> assign(:lab_errors, %{})
    |> assign(
      :lab_form,
      to_form(
        %{"measured_on" => today, "consultation_note_id" => "", "values" => %{}},
        as: :labs
      )
    )
  end

  # ── Events ───────────────────────────────────────────────────────────────────

  def handle_event("labs_validate", %{"labs" => params}, socket),
    do: assign(socket, :lab_form, to_form(form_params(params), as: :labs))

  def handle_event("labs_save", params, socket) do
    params = form_params(Map.get(params, "labs", %{}))
    %{current_user: %{id: professional_id}, client: client} = socket.assigns
    socket = assign(socket, :lab_form, to_form(params, as: :labs))

    with {:ok, socket, record} <- ensure_record(socket, professional_id, client),
         {:ok, [first | _]} <-
           Professionals.create_client_lab_values(professional_id, record, params) do
      socket
      |> assign(:lab_selected, first.marker)
      |> reset_form()
      |> put_flash(:info, gettext("Lab values saved."))
      |> changed()
    else
      {:error, :no_values} ->
        assign(socket, :lab_errors, %{base: :no_values})

      {:error, %{} = errors} ->
        socket
        |> assign(:lab_errors, errors)
        |> put_flash(:error, gettext("Some values could not be saved. Check the form."))

      {:error, _reason} ->
        put_flash(socket, :error, gettext("The lab values could not be saved."))
    end
  end

  def handle_event("labs_select", %{"marker" => marker}, socket) do
    if marker in LabMarkers.keys(),
      do: assign(socket, :lab_selected, marker),
      else: socket
  end

  def handle_event("labs_delete", %{"id" => id}, socket) do
    professional_id = socket.assigns.current_user.id

    with {id, ""} <- Integer.parse(to_string(id)),
         {:ok, _deleted} <- Professionals.delete_client_lab_value(professional_id, id) do
      socket
      |> put_flash(:info, gettext("Lab value deleted."))
      |> changed()
    else
      _ -> put_flash(socket, :error, gettext("Lab value not found."))
    end
  end

  def handle_event(_event, _params, socket), do: socket

  # The file is created on the first values, as on every first write to it.
  defp ensure_record(%{assigns: %{record: nil}} = socket, professional_id, client) do
    case Professionals.ensure_client_record(professional_id, client) do
      {:ok, record} -> {:ok, assign(socket, :record, record), record}
      {:error, reason} -> {:error, reason}
    end
  end

  defp ensure_record(socket, _professional_id, _client),
    do: {:ok, socket, socket.assigns.record}

  # The list, the Timeline and the access log are read again.
  defp changed(socket) do
    socket
    |> assign(timeline: nil, access_log: nil)
    |> assign_labs()
  end

  defp form_params(params) when is_map(params) do
    values =
      case params["values"] do
        %{} = values ->
          for key <- LabMarkers.keys(), is_binary(values[key]), into: %{}, do: {key, values[key]}

        _ ->
          %{}
      end

    %{
      "measured_on" => string(params["measured_on"]),
      "consultation_note_id" => string(params["consultation_note_id"]),
      "values" => values
    }
  end

  defp form_params(_params), do: form_params(%{})

  defp string(value) when is_binary(value), do: value
  defp string(_value), do: ""

  # ── View ─────────────────────────────────────────────────────────────────────

  attr(:values, :any, required: true, doc: "the file's lab values, newest first, or nil")
  attr(:adult_ranges?, :boolean, default: false)
  attr(:selected, :string, default: nil)
  attr(:form, :any, default: nil)
  attr(:errors, :map, default: %{})
  attr(:visits, :list, default: [])
  attr(:readonly, :boolean, default: false)
  attr(:class, :string, default: "mb-6")

  def labs_panel(assigns) do
    by_marker = Enum.group_by(assigns.values || [], & &1.marker)

    assigns =
      assigns
      |> assign(
        :summary,
        for(key <- LabMarkers.keys(), Map.has_key?(by_marker, key), do: {key, by_marker[key]})
      )
      |> assign(:selected_values, Map.get(by_marker, assigns.selected, []))

    assigns = assign(assigns, :chart, chart(assigns.selected, assigns.selected_values))

    ~H"""
    <.panel_card id="client-labs" class={@class}>
      <h2 class="text-base font-semibold text-parchment inline-flex items-center gap-2">
        <.icon name="hero-beaker" class="w-4 h-4 text-basil" />
        {gettext("Lab values")}
      </h2>
      <p class="mt-1 text-xs text-parchment-dim">
        {gettext("Only you see them; the client does not.")}
      </p>

      <p :if={@summary == []} id="client-labs-empty" class="mt-3 text-sm text-parchment-dim">
        {gettext("No lab values yet.")}
      </p>

      <ul :if={@summary != []} id="client-labs-summary" class="mt-3 divide-y divide-ink-panel2">
        <li :for={{key, [latest | _]} <- @summary} id={"client-labs-marker-#{key}"}>
          <button
            type="button"
            phx-click="labs_select"
            phx-value-marker={key}
            aria-pressed={to_string(@selected == key)}
            class={[
              "flex w-full min-h-[44px] flex-wrap items-baseline gap-x-3 gap-y-1 py-2 text-left",
              @selected == key && "text-paprika"
            ]}
          >
            <span class={[
              "min-w-0 flex-1 text-sm font-medium",
              if(@selected == key, do: "text-paprika", else: "text-parchment")
            ]}>
              {LabLabels.marker_label(key)}
            </span>
            <span class="text-sm tabular-nums text-parchment">
              {LabLabels.reading_text(key, latest.value)}
            </span>
            <span class="text-xs tabular-nums text-parchment-dim">
              {DateFmt.short(latest.measured_on)}
            </span>
            <span
              :if={@adult_ranges? && LabLabels.range_text(key)}
              class="basis-full text-xs text-parchment-dim"
            >
              {LabLabels.range_text(key)}
            </span>
          </button>
        </li>
      </ul>

      <div :if={@selected_values != []} id="client-labs-detail" class="mt-4">
        <h3 class="text-sm font-semibold text-parchment">
          {LabLabels.marker_label(@selected)}
          <span class="font-normal text-parchment-dim">({LabLabels.unit(@selected)})</span>
        </h3>
        <div :if={@chart} id="client-labs-chart" class="mt-2">
          {@chart}
        </div>
        <div class="mt-2 overflow-x-auto">
          <table class="w-full text-xs sm:text-sm">
            <thead>
              <tr class="text-left text-xs text-parchment-dim">
                <th class="py-1.5 pr-2 font-medium">{gettext("Date")}</th>
                <th class="py-1.5 pr-2 font-medium">{gettext("Value")}</th>
                <th class="py-1.5 pr-2 font-medium">{gettext("Visit")}</th>
                <th :if={!@readonly} class="py-1.5">
                  <span class="sr-only">{gettext("Delete")}</span>
                </th>
              </tr>
            </thead>
            <tbody class="divide-y divide-ink-panel2">
              <tr :for={value <- @selected_values} id={"client-lab-value-#{value.id}"}>
                <td class="py-1.5 pr-2 tabular-nums text-parchment">
                  {DateFmt.short(value.measured_on)}
                </td>
                <td class="py-1.5 pr-2 tabular-nums text-parchment whitespace-nowrap">
                  {LabLabels.value_text(value.marker, value.value)} {value.unit}
                </td>
                <td class="py-1.5 pr-2 text-parchment-dim">
                  {visit_text(value)}
                </td>
                <td :if={!@readonly} class="py-1 text-right">
                  <.action
                    variant={:danger}
                    size={:sm}
                    phx-click="labs_delete"
                    phx-value-id={value.id}
                    data-confirm={gettext("Delete this lab value? This cannot be undone.")}
                  >
                    {gettext("Delete")}
                  </.action>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
        <p class="mt-2 text-xs text-parchment-dim">
          {gettext("Reference ranges differ between labs; the report's own range applies.")}
        </p>
      </div>

      <details
        :if={!@readonly && @form}
        id="client-labs-add"
        class="mt-4 border-t border-ink-panel2 pt-4"
        open={@errors != %{}}
        phx-mounted={JS.ignore_attributes(["open"])}
      >
        <summary class="cursor-pointer text-sm font-semibold text-parchment min-h-[44px] flex items-center">
          {gettext("Add lab results")}
        </summary>
        <.form
          for={@form}
          id="client-labs-form"
          phx-change="labs_validate"
          phx-submit="labs_save"
          class="mt-2 space-y-3"
        >
          <div class="grid grid-cols-1 gap-3 sm:grid-cols-2">
            <label class="block">
              <span class="block text-xs text-parchment-dim mb-1">
                {gettext("Date of the results")}
              </span>
              <input
                type="date"
                name="labs[measured_on]"
                id="client-labs-measured-on"
                value={@form.params["measured_on"]}
                class="w-full rounded-lg border border-ink-panel2 bg-ink px-3 py-1.5 text-sm text-parchment"
              />
              <.lab_error errors={@errors} key={:measured_on} />
            </label>
            <label class="block">
              <span class="block text-xs text-parchment-dim mb-1">
                {gettext("Visit (optional)")}
              </span>
              <select
                name="labs[consultation_note_id]"
                id="client-labs-visit"
                class="w-full rounded-lg border border-ink-panel2 bg-ink pl-3 pr-8 py-1.5 text-sm text-parchment"
              >
                <option value="">{gettext("No visit")}</option>
                <option
                  :for={visit <- @visits}
                  value={visit.id}
                  selected={@form.params["consultation_note_id"] == to_string(visit.id)}
                >
                  {visit_option(visit)}
                </option>
              </select>
              <.lab_error errors={@errors} key={:consultation_note_id} />
            </label>
          </div>

          <div class="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-3">
            <label :for={marker <- LabMarkers.all()} class="block">
              <span class="block text-xs text-parchment-dim mb-1">
                {LabLabels.marker_label(marker.key)}
              </span>
              <span class="flex items-center gap-2">
                <input
                  type="text"
                  inputmode="decimal"
                  autocomplete="off"
                  name={"labs[values][#{marker.key}]"}
                  id={"client-labs-value-#{marker.key}"}
                  value={@form.params["values"][marker.key]}
                  class="min-w-0 flex-1 rounded-lg border border-ink-panel2 bg-ink px-3 py-1.5 text-sm text-parchment tabular-nums"
                />
                <span class="shrink-0 text-xs text-parchment-dim">{marker.unit}</span>
              </span>
              <.lab_error errors={@errors} key={marker.key} />
            </label>
          </div>

          <.lab_error errors={@errors} key={:base} />

          <.action type="submit" variant={:secondary} size={:sm} phx-disable-with={gettext("Saving…")}>
            {gettext("Save lab values")}
          </.action>
        </.form>
      </details>
    </.panel_card>
    """
  end

  attr(:errors, :map, required: true)
  attr(:key, :any, required: true)

  defp lab_error(assigns) do
    ~H"""
    <span :if={Map.has_key?(@errors, @key)} class="mt-1 block text-xs text-status-crit">
      {LabLabels.error_text(@errors[@key], @key)}
    </span>
    """
  end

  defp chart(_key, []), do: nil

  defp chart(key, values) do
    values
    |> Enum.reverse()
    |> Enum.map(&%{date: &1.measured_on, value: &1.value})
    |> MeasurementChart.lab_trend_svg(
      LabLabels.marker_label(key),
      LabLabels.unit(key),
      &LabLabels.value_text(key, &1)
    )
  end

  defp visit_text(%{visit_number: n}) when is_integer(n),
    do: gettext("Visit %{number}", number: n)

  defp visit_text(%{consultation_note_id: id}) when is_integer(id), do: gettext("Visit")
  defp visit_text(_value), do: "—"

  defp visit_option(visit) do
    number =
      if visit.visit_number,
        do: gettext("Visit %{number}", number: visit.visit_number),
        else: gettext("Visit")

    case visit.visit_date do
      %Date{} = date -> number <> " · " <> DateFmt.short(date)
      _ -> number
    end
  end
end
