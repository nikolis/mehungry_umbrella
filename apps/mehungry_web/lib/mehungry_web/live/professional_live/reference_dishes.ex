defmodule MehungryWeb.ProfessionalLive.ReferenceDishes do
  @moduledoc """
  Admin page for the Greek everyday-dish catalogue (worklist 6-B,
  `Mehungry.Food.ReferenceDishes`): the dish list with its reference recipes,
  "Generate" per dish or for every dish not started, and the review — our
  recipe beside the reference's ingredient list — with Approve (the recipe goes
  public) / Reject / Regenerate. Rows update live as the background jobs finish.
  """
  use MehungryWeb, :live_view

  alias Mehungry.Food.{MacroAdapter, ReferenceDishes, ReferenceDishWarnings}

  @group_titles %{
    "everyday" => "Everyday Greek dishes",
    "low_fodmap" => "Low-FODMAP versions",
    "sweet_potato" => "Sweet potato"
  }

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Phoenix.PubSub.subscribe(Mehungry.PubSub, ReferenceDishes.topic())

    owners = ReferenceDishes.owner_options()

    {:ok,
     socket
     |> assign(:page_title, "Greek dish catalogue")
     |> assign(:owners, owners)
     |> assign(:owner_id, owners |> List.first() |> then(&(&1 && elem(&1, 1))))
     |> assign(:open, nil)
     |> load_rows()}
  end

  defp load_rows(socket) do
    rows = ReferenceDishes.rows_by_key()

    socket
    |> assign(:rows, rows)
    |> assign(:warnings, Map.new(rows, fn {key, row} -> {key, ReferenceDishes.warnings(row)} end))
  end

  @impl true
  def handle_info({:reference_dish, _key}, socket), do: {:noreply, load_rows(socket)}

  @impl true
  def handle_event("owner", %{"owner_id" => id}, socket),
    do: {:noreply, assign(socket, :owner_id, String.to_integer(id))}

  def handle_event("generate", %{"key" => key}, socket) do
    case socket.assigns.owner_id do
      nil ->
        {:noreply, put_flash(socket, :error, "Choose who owns the recipes first.")}

      owner_id ->
        case ReferenceDishes.generate(key, owner_id) do
          {:ok, _} ->
            {:noreply, load_rows(socket)}

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, "Not started: #{inspect(reason)}")}
        end
    end
  end

  def handle_event("generate_missing", _params, socket) do
    case socket.assigns.owner_id do
      nil ->
        {:noreply, put_flash(socket, :error, "Choose who owns the recipes first.")}

      owner_id ->
        n = ReferenceDishes.generate_missing(owner_id)

        {:noreply,
         socket
         |> load_rows()
         |> put_flash(
           :info,
           "Started #{n} dishes. They are made one at a time (about 1–2 minutes each)."
         )}
    end
  end

  def handle_event("toggle", %{"key" => key}, socket),
    do: {:noreply, assign(socket, :open, if(socket.assigns.open == key, do: nil, else: key))}

  def handle_event("approve", %{"key" => key}, socket),
    do: review(socket, ReferenceDishes.approve(key, socket.assigns.current_user.id))

  def handle_event("reject", %{"key" => key}, socket),
    do: review(socket, ReferenceDishes.reject(key, socket.assigns.current_user.id))

  defp review(socket, {:ok, _}), do: {:noreply, load_rows(socket)}

  defp review(socket, {:error, reason}),
    do: {:noreply, put_flash(socket, :error, "Not changed: #{inspect(reason)}")}

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> assign(:dishes, ReferenceDishes.dishes())
      |> assign(:group_titles, @group_titles)
      |> assign(:counts, counts(assigns.rows, ReferenceDishes.dishes()))

    ~H"""
    <div class="max-w-5xl mx-auto p-4 space-y-6">
      <div>
        <h1 class="text-2xl font-semibold text-parchment">Greek dish catalogue</h1>
        <p class="text-sm text-parchment-dim mt-1 max-w-3xl">
          Everyday Greek dishes for the meal planner and the meal dialog. Each dish has a
          reference recipe on argiro.gr or gastronomos.gr; the AI writes our own version of
          it from our food database (same ingredients and amounts, its own wording, a link to
          the reference). Low-FODMAP dishes get the usual swaps and are checked against the
          low-FODMAP phase. A recipe stays private until you approve it.
        </p>
      </div>

      <section class="bg-ink-panel border border-ink-panel2/60 rounded-xl p-4 flex flex-wrap items-end gap-4">
        <form id="owner-form" phx-change="owner" class="min-w-64">
          <label class="block text-xs text-parchment-dim mb-1" for="owner_id">
            Recipes are owned by
          </label>
          <select
            id="owner_id"
            name="owner_id"
            class="w-full rounded-lg bg-ink border-ink-panel2 text-parchment text-sm"
          >
            <option :for={{label, id} <- @owners} value={id} selected={id == @owner_id}>
              {label}
            </option>
          </select>
          <p :if={@owners == []} class="text-xs text-rose-400 mt-1">
            No bot account yet — create one in the AI bot settings first.
          </p>
        </form>
        <button
          id="generate-missing"
          phx-click="generate_missing"
          disabled={@owner_id == nil or @counts.not_started + @counts.failed == 0}
          data-confirm={"Generate #{@counts.not_started + @counts.failed} recipes? Each is one paid AI run."}
          class="px-3 py-2 rounded-lg bg-paprika hover:bg-paprika-soft text-white text-sm font-medium disabled:opacity-40"
        >
          Generate all not started or failed ({@counts.not_started + @counts.failed})
        </button>
        <p class="text-xs text-parchment-dim" id="dish-counts">
          {@counts.approved} approved · {@counts.pending_review} to review · {@counts.generating} generating · {@counts.failed} failed · {@counts.rejected} rejected
        </p>
      </section>

      <section :for={group <- ReferenceDishes.groups()} class="space-y-2" id={"group-#{group}"}>
        <h2 class="text-lg font-semibold text-parchment">
          {@group_titles[group]}
          <span class="text-sm font-normal text-parchment-dim">
            ({Enum.count(@dishes, &(&1["group"] == group))})
          </span>
        </h2>

        <div
          :for={dish <- Enum.filter(@dishes, &(&1["group"] == group))}
          id={"dish-#{dish["key"]}"}
          class="bg-ink-panel border border-ink-panel2/60 rounded-xl"
        >
          <.dish_row
            dish={dish}
            row={@rows[dish["key"]]}
            warnings={@warnings[dish["key"]] || %{recipe: [], lines: %{}}}
            open={@open == dish["key"]}
          />
        </div>
      </section>
    </div>
    """
  end

  attr :dish, :map, required: true
  attr :row, :any, required: true
  attr :warnings, :map, required: true
  attr :open, :boolean, required: true

  defp dish_row(assigns) do
    assigns =
      assigns
      |> assign(:status, (assigns.row && assigns.row.status) || "not_started")
      |> assign(:warning_count, ReferenceDishWarnings.count(assigns.warnings))

    ~H"""
    <div class="flex flex-wrap items-center gap-3 p-3">
      <div class="flex-1 min-w-48">
        <div class="text-sm font-medium text-parchment">{@dish["name"]}</div>
        <a
          href={@dish["url"]}
          target="_blank"
          rel="noopener"
          class="text-xs text-paprika-soft hover:underline break-all"
        >
          {URI.parse(@dish["url"]).host |> String.replace_prefix("www.", "")}
        </a>
        <span :if={@row && @row.recipe} class="text-xs text-parchment-dim">
          · {@row.recipe.title}
        </span>
      </div>
      <span class={[
        "px-2 py-0.5 rounded-full text-[11px] font-semibold border",
        status_class(@status)
      ]}>
        {status_label(@status)}
      </span>
      <span
        :if={@row && @row.check_issues != []}
        class="px-2 py-0.5 rounded-full text-[11px] font-semibold border border-amber-500/40 text-amber-300"
      >
        ⚠ {length(@row.check_issues)} check
      </span>
      <span
        :if={@warning_count > 0}
        class="px-2 py-0.5 rounded-full text-[11px] font-semibold border border-rose-500/50 text-rose-300"
        title="Ingredient lines to check — open Review or Edit ingredients"
      >
        ⚠ {@warning_count} ingredient {if @warning_count == 1, do: "warning", else: "warnings"}
      </span>
      <div class="flex gap-2">
        <button
          :if={@row && @row.recipe}
          phx-click="toggle"
          phx-value-key={@dish["key"]}
          class="px-2 py-1 rounded-md border border-ink-panel2 text-xs text-parchment hover:bg-ink-panel2"
        >
          {if @open, do: "Close", else: "Review"}
        </button>
        <.link
          :if={@row && @row.recipe && @status != "generating"}
          navigate={~p"/professional/reference-dishes/#{@dish["key"]}/edit"}
          class="px-2 py-1 rounded-md border border-ink-panel2 text-xs text-parchment hover:bg-ink-panel2"
        >
          Edit ingredients
        </.link>
        <button
          :if={@status in ["not_started", "failed", "rejected", "pending_review"]}
          phx-click="generate"
          phx-value-key={@dish["key"]}
          data-confirm={
            @status == "pending_review" &&
              "Make a new recipe for this dish? The one waiting for review is deleted."
          }
          class="px-2 py-1 rounded-md border border-ink-panel2 text-xs text-parchment hover:bg-ink-panel2"
        >
          {if @status == "not_started", do: "Generate", else: "Regenerate"}
        </button>
      </div>
    </div>
    <p :if={@status == "failed" && @row.error} class="px-3 pb-3 text-xs text-rose-400">
      {@row.error}
    </p>
    <.review
      :if={@open && @row && @row.recipe}
      dish={@dish}
      row={@row}
      status={@status}
      warnings={@warnings}
      warning_count={@warning_count}
    />
    """
  end

  attr :dish, :map, required: true
  attr :row, :any, required: true
  attr :status, :string, required: true
  attr :warnings, :map, required: true
  attr :warning_count, :integer, required: true

  defp review(assigns) do
    assigns = assign(assigns, :macros, MacroAdapter.per_serving_macros(assigns.row.recipe))

    ~H"""
    <div class="border-t border-ink-panel2/60 p-3 space-y-3" id={"review-#{@dish["key"]}"}>
      <ul :if={@row.check_issues != []} class="text-xs text-amber-300 space-y-0.5">
        <li :for={issue <- @row.check_issues}>
          ⚠ Still holds a food the low-FODMAP phase excludes: {issue}
        </li>
      </ul>
      <ul :if={@warnings.recipe != []} class="text-xs text-rose-300 space-y-0.5">
        <li :for={msg <- @warnings.recipe}>⚠ {msg}</li>
      </ul>
      <div class="grid md:grid-cols-2 gap-4">
        <div>
          <h3 class="text-xs uppercase tracking-wide text-parchment-dim mb-1">Reference</h3>
          <div class="text-sm text-parchment font-medium">{@row.source_title}</div>
          <ul class="mt-1 text-xs text-parchment space-y-0.5 list-disc pl-4">
            <li :for={line <- @row.source_ingredients}>{line}</li>
          </ul>
        </div>
        <div>
          <h3 class="text-xs uppercase tracking-wide text-parchment-dim mb-1">Ours</h3>
          <div class="text-sm text-parchment font-medium">{@row.recipe.title}</div>
          <div class="text-xs text-parchment-dim">
            {@row.recipe.servings} servings
            <span :if={@macros[:kcal]}>
              · {round(@macros.kcal)} kcal · P {round(@macros.protein_g)} g · C {round(
                @macros.carbs_g
              )} g · F {round(@macros.fat_g)} g per serving
            </span>
          </div>
          <ul class="mt-1 text-xs text-parchment space-y-0.5 list-disc pl-4">
            <li :for={ri <- @row.recipe.recipe_ingredients} id={"line-#{ri.id}"}>
              <span class={@warnings.lines[ri.id] && "text-rose-300"}>
                {ingredient_line(ri)}
              </span>
              <span
                :for={msg <- @warnings.lines[ri.id] || []}
                class="block text-[11px] text-rose-300/90 pl-2"
              >
                ⚠ {msg}
              </span>
            </li>
          </ul>
        </div>
      </div>
      <p :if={@row.recipe.description} class="text-xs text-parchment-dim">
        {@row.recipe.description}
      </p>
      <ol class="text-xs text-parchment space-y-1 list-decimal pl-4">
        <li :for={step <- Enum.sort_by(@row.recipe.steps || [], & &1.index)}>{step.description}</li>
      </ol>
      <div class="flex gap-2">
        <.link
          navigate={~p"/professional/reference-dishes/#{@dish["key"]}/edit"}
          class="px-3 py-1.5 rounded-lg border border-ink-panel2 text-parchment text-xs font-medium hover:bg-ink-panel2"
        >
          Edit ingredients
        </.link>
        <button
          :if={@status != "approved"}
          phx-click="approve"
          phx-value-key={@dish["key"]}
          data-confirm={
            @warning_count > 0 &&
              "This recipe still has #{@warning_count} ingredient warnings. Make it public anyway?"
          }
          class="px-3 py-1.5 rounded-lg bg-basil hover:opacity-90 text-white text-xs font-medium"
        >
          Approve — make public
        </button>
        <button
          :if={@status != "rejected"}
          phx-click="reject"
          phx-value-key={@dish["key"]}
          class="px-3 py-1.5 rounded-lg border border-rose-500/50 text-rose-300 text-xs font-medium hover:bg-rose-500/10"
        >
          {if @status == "approved", do: "Unpublish", else: "Reject"}
        </button>
      </div>
    </div>
    """
  end

  # "2 medium (220 g) Onions, raw" / "150 gram Feta cheese" / "2 (no unit) Onions, raw".
  @doc false
  def ingredient_line(ri) do
    name = (ri.ingredient && ri.ingredient.name) || "?"
    qty = ri.quantity && :erlang.float_to_binary(ri.quantity * 1.0, [:compact, decimals: 2])

    unit =
      if is_nil(ri.measurement_unit_id) and is_nil(ri.ingredient_portion_id),
        do: "(no unit)",
        else: Mehungry.Food.RecipeIngredient.unit_label(ri)

    grams =
      case ReferenceDishWarnings.line_grams(ri) do
        g when is_number(g) and unit not in ["g", "gram", "grams", "(no unit)"] ->
          "(#{round(g)} g)"

        _ ->
          nil
      end

    Enum.join(Enum.reject([qty, unit, grams, name], &is_nil/1), " ")
  end

  defp counts(rows, dishes) do
    statuses = Enum.map(dishes, &((rows[&1["key"]] && rows[&1["key"]].status) || "not_started"))
    freq = Enum.frequencies(statuses)

    Map.new(
      ~w(not_started generating pending_review approved rejected failed)a,
      &{&1, Map.get(freq, Atom.to_string(&1), 0)}
    )
  end

  defp status_label("not_started"), do: "Not started"
  defp status_label("generating"), do: "Generating…"
  defp status_label("pending_review"), do: "To review"
  defp status_label("approved"), do: "Approved"
  defp status_label("rejected"), do: "Rejected"
  defp status_label("failed"), do: "Failed"

  defp status_class("approved"), do: "border-basil/50 text-basil"
  defp status_class("pending_review"), do: "border-paprika/50 text-paprika-soft"
  defp status_class("generating"), do: "border-sky-500/40 text-sky-300"
  defp status_class("failed"), do: "border-rose-500/50 text-rose-300"
  defp status_class(_), do: "border-ink-panel2 text-parchment-dim"
end
