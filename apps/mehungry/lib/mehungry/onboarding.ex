defmodule Mehungry.Onboarding do
  @moduledoc """
  Database-driven, admin-editable onboarding questions and the answers to them.

  Two surfaces share one engine (see `Onboarding.Question` for the `scope` model):

    * **Normal-user onboarding** — admin-authored `"user"` questions appended to
      the first-run wizard (`MehungryWeb.Onboarding.FormComponent`). Answers are
      stored against the platform user (`subject_type: "user"`), and surfaced to a
      nutritionist on that user's client file.
    * **Nutritionist client questionnaire** — an admin-authored `"client_default"`
      template that is **snapshotted on first use** (`ensure_client_questions/1`)
      into per-nutritionist `"client"` questions the nutritionist fully owns; the
      client self-fills them (`subject_type: "professional_client"`).

  Questions are facts here; the existing typed `Accounts.UserProfile` columns and
  `Professionals.ClientIntake` clinical fields are untouched.
  """
  import Ecto.Query, warn: false

  alias Mehungry.Repo
  alias Mehungry.Onboarding.{Question, Answer}
  alias Mehungry.Professionals.DietaryHistory.Fields

  # ── Questions ──────────────────────────────────────────────────────────────

  @doc "All questions in a scope (optionally a nutritionist's own set), ordered."
  def list_questions(scope, professional_id \\ nil) do
    scope
    |> scope_query(professional_id)
    |> order_by([q], asc: q.position, asc: q.id)
    |> Repo.all()
  end

  @doc "Only the active questions in a scope, ordered — what the wizard/form renders."
  def list_active_questions(scope, professional_id \\ nil) do
    scope
    |> scope_query(professional_id)
    |> where([q], q.active == true)
    |> order_by([q], asc: q.position, asc: q.id)
    |> Repo.all()
  end

  @doc """
  The questions a client of `professional_id` answers: the nutritionist's
  active questions (seeded from the template on first use) without the
  clinician-only ones (5-F).
  """
  def list_client_questions(professional_id) do
    ensure_client_questions(professional_id)

    "client"
    |> list_active_questions(professional_id)
    |> Enum.reject(&Question.clinician_only?/1)
  end

  defp scope_query(scope, nil),
    do: from(q in Question, where: q.scope == ^scope and is_nil(q.professional_id))

  defp scope_query(scope, professional_id),
    do: from(q in Question, where: q.scope == ^scope and q.professional_id == ^professional_id)

  def get_question!(id), do: Repo.get!(Question, id)

  @doc "Fetch a question only if it belongs to this nutritionist's `client` set (else nil)."
  def get_client_question(professional_id, id),
    do: Repo.get_by(Question, id: id, scope: "client", professional_id: professional_id)

  def change_question(%Question{} = question, attrs \\ %{}),
    do: Question.changeset(question, attrs)

  def create_question(attrs) do
    %Question{}
    |> Question.changeset(put_default_position(attrs))
    |> Repo.insert()
  end

  def update_question(%Question{} = question, attrs) do
    question
    |> Question.changeset(attrs)
    |> Repo.update()
  end

  def delete_question(%Question{} = question), do: Repo.delete(question)

  @doc """
  Swap a question with its neighbour (`:up`/`:down`) within its own scope set,
  so the admin/nutritionist can reorder the questionnaire.
  """
  def move_question(%Question{} = question, direction) when direction in [:up, :down] do
    siblings = list_questions(question.scope, question.professional_id)
    idx = Enum.find_index(siblings, &(&1.id == question.id))
    swap_idx = if direction == :up, do: idx - 1, else: idx + 1

    if is_integer(idx) and swap_idx >= 0 and swap_idx < length(siblings) do
      other = Enum.at(siblings, swap_idx)

      Repo.transaction(fn ->
        set_position(question, other.position)
        set_position(other, question.position)
      end)

      :ok
    else
      :noop
    end
  end

  defp set_position(%Question{} = q, position),
    do: q |> Ecto.Changeset.change(position: position) |> Repo.update!()

  defp put_default_position(attrs) do
    scope = indiff_get(attrs, :scope)
    professional_id = indiff_get(attrs, :professional_id)

    position =
      case indiff_get(attrs, :position) do
        pos when pos in [nil, ""] -> next_position(scope, professional_id)
        pos -> pos
      end

    key = if Map.has_key?(attrs, "scope"), do: "position", else: :position
    Map.put(attrs, key, position)
  end

  defp next_position(scope, professional_id) do
    max =
      scope
      |> scope_query(professional_id)
      |> select([q], max(q.position))
      |> Repo.one()

    (max || -1) + 1
  end

  defp indiff_get(attrs, key), do: Map.get(attrs, key, Map.get(attrs, to_string(key)))

  # ── Snapshot the admin default into a nutritionist's own set ─────────────────

  @doc """
  Copy the active `"client_default"` template into this nutritionist's own
  `"client"` questions the first time it's needed. Idempotent — a no-op once the
  nutritionist has any `"client"` rows, so later edits (theirs or the admin's)
  never clobber the snapshot. Returns the nutritionist's current question list.
  """
  def ensure_client_questions(professional_id) when not is_nil(professional_id) do
    # A plain read once seeded (every call after the first): the transaction
    # is only for the one-time seed. It takes a per-nutritionist advisory lock
    # and re-checks under it, so two first calls at once (the client file and
    # the client's questionnaire) can't both copy the template.
    case list_questions("client", professional_id) do
      [] ->
        Repo.transaction(fn ->
          Repo.query!(
            "SELECT pg_advisory_xact_lock(hashtext('onboarding_client_seed:' || $1::text))",
            [to_string(professional_id)]
          )

          case list_questions("client", professional_id) do
            [] -> seed_client_from_default(professional_id)
            existing -> existing
          end
        end)
        |> case do
          {:ok, questions} -> questions
        end

      existing ->
        existing
    end
  end

  defp seed_client_from_default(professional_id) do
    for template <- list_active_questions("client_default") do
      %Question{}
      |> Question.changeset(%{
        scope: "client",
        professional_id: professional_id,
        prompt_en: template.prompt_en,
        prompt_el: template.prompt_el,
        question_type: template.question_type,
        value_kind: template.value_kind,
        required: template.required,
        position: template.position,
        active: template.active,
        source_key: template.source_key,
        audience: template.audience,
        options: Enum.map(template.options, &Map.from_struct/1)
      })
      |> Repo.insert!()
    end

    list_questions("client", professional_id)
  end

  # ── Answers ──────────────────────────────────────────────────────────────────

  @doc "Answers for a subject as a `%{question_id => %Answer{}}` map."
  def get_answers(subject_type, subject_id) do
    Answer
    |> where([a], a.subject_type == ^subject_type and a.subject_id == ^subject_id)
    |> Repo.all()
    |> Map.new(&{&1.question_id, &1})
  end

  @doc """
  The text of a subject's answers to the questions seeded from `source_keys`
  (`DietaryHistory.Fields` keys such as `"allergies"`), one string per
  answered question: the typed value, else the chosen options' labels in
  `locale`. Blank answers are left out (8-C).
  """
  @doc """
  `%{source_key => %Answer{}}` for a subject's answers to the questions with
  those `source_keys` (9-A: the pregnancy answer is read by its option key,
  not its label). Blank answers are left out.
  """
  def answers_by_source_key(subject_type, subject_id, source_keys) do
    from(a in Answer,
      join: q in assoc(a, :question),
      where:
        a.subject_type == ^subject_type and a.subject_id == ^subject_id and
          q.source_key in ^source_keys,
      select: {q.source_key, a}
    )
    |> Repo.all()
    |> Enum.filter(fn {_key, a} -> answered?(a) end)
    |> Map.new()
  end

  def answer_texts(subject_type, subject_id, source_keys, locale \\ "el") do
    from(a in Answer,
      join: q in assoc(a, :question),
      where:
        a.subject_type == ^subject_type and a.subject_id == ^subject_id and
          q.source_key in ^source_keys,
      order_by: [q.position, a.id],
      select: {q, a}
    )
    |> Repo.all()
    |> Enum.map(fn {q, a} -> answer_text(q, a, locale) end)
    |> Enum.reject(&(&1 in [nil, ""]))
  end

  defp answer_text(_q, %Answer{value_text: text}, _locale)
       when is_binary(text) and text != "",
       do: String.trim(text)

  defp answer_text(%Question{options: options}, %Answer{selected_options: keys}, locale) do
    options
    |> Enum.filter(&(&1.key in (keys || [])))
    |> Enum.map_join(", ", &((locale == "el" && &1.label_el) || &1.label_en))
  end

  @doc """
  Whether an answer holds something: typed text or a chosen option. A saved
  blank (the form saves every field) is not an answer (9-E).
  """
  def answered?(%Answer{value_text: text}) when is_binary(text) and text != "",
    do: String.trim(text) != ""

  def answered?(%Answer{selected_options: [_ | _]}), do: true
  def answered?(_answer), do: false

  @doc "Display-ready `{question, answer}` pairs for a user, ordered by position."
  def answers_for_user(user_id), do: display_answers("user", user_id)

  @doc "Display-ready `{question, answer}` pairs for a client, ordered by position."
  def answers_for_client(professional_client_id),
    do: display_answers("professional_client", professional_client_id)

  defp display_answers(subject_type, subject_id) do
    answers = subject_type |> get_answers(subject_id) |> Map.values()

    questions =
      case Enum.map(answers, & &1.question_id) do
        [] -> %{}
        ids -> from(q in Question, where: q.id in ^ids) |> Repo.all() |> Map.new(&{&1.id, &1})
      end

    answers
    |> Enum.map(&{Map.get(questions, &1.question_id), &1})
    |> Enum.sort_by(fn {q, a} -> {(q && q.position) || 9_999, a.id} end)
  end

  @doc """
  Upsert every answer in `params` (keyed by question id → `%{"value_text" =>,
  "selected_options" =>}`) for the given subject, validated against `questions`
  (the live question set). One row per question; re-submitting replaces it.

  Saving a client file's answers (`"professional_client"`) writes one line in
  that file's access log (D-8) — that they changed, never what they say.
  `opts[:actor_id]` is the account that saved them (default: the nutritionist).
  """
  def upsert_answers(subject_type, subject_id, params, questions, opts \\ []) do
    result = do_upsert_answers(subject_type, subject_id, params, questions)

    with {:ok, _answers} <- result, "professional_client" <- subject_type do
      Mehungry.Professionals.AccessLog.log_record(
        subject_id,
        "questionnaire_changed",
        Keyword.take(opts, [:actor_id])
      )
    end

    result
  end

  defp do_upsert_answers(subject_type, subject_id, params, questions) do
    Repo.transaction(fn ->
      for question <- questions do
        answer_params = Map.get(params, to_string(question.id)) || %{}

        selected =
          answer_params
          |> Map.get("selected_options", [])
          |> List.wrap()
          |> Enum.reject(&(&1 in [nil, ""]))

        %Answer{}
        |> Answer.changeset(%{
          question_id: question.id,
          subject_type: subject_type,
          subject_id: subject_id,
          value_text: Map.get(answer_params, "value_text"),
          selected_options: selected,
          prompt_snapshot: question.prompt_en
        })
        |> Repo.insert!(
          on_conflict: {:replace, replaced_fields(question)},
          conflict_target: [:question_id, :subject_type, :subject_id]
        )
      end
    end)
  end

  # A choice question sends no text, so saving it keeps the text answered
  # before the question became a choice (5-F: smoking, alcohol).
  defp replaced_fields(%Question{} = question) do
    if Question.choice_type?(question.question_type),
      do: [:selected_options, :prompt_snapshot, :updated_at],
      else: [:value_text, :selected_options, :prompt_snapshot, :updated_at]
  end

  # ── Seeds ────────────────────────────────────────────────────────────────────

  @doc """
  Seed the admin `"client_default"` template from the legacy hardcoded
  `DietaryHistory.Fields` questionnaire (idempotent). `"user"` scope starts empty
  — the diet/language/calorie essentials stay hardcoded and the admin adds extras.
  Call from seeds / a release console after migrating.
  """
  # The template's typed and clinician-only questions (5-F): the assessment
  # items are the nutritionist's own (recorded on the intake, never asked of the
  # client); smoking and alcohol are choices.
  @clinician_keys ~w(observations notes expectations_assessment reason_justification)
  @template_overrides Map.merge(
                        Map.new(@clinician_keys, &{&1, %{audience: "clinician"}}),
                        %{
                          "smoking" => %{
                            question_type: "single_choice",
                            options: [
                              %{key: "no", label_en: "No", label_el: "Όχι"},
                              %{key: "yes", label_en: "Yes", label_el: "Ναι"},
                              %{key: "former", label_en: "Used to", label_el: "Παλαιότερα"}
                            ]
                          },
                          "alcohol" => %{
                            question_type: "single_choice",
                            options: [
                              %{key: "never", label_en: "Never", label_el: "Ποτέ"},
                              %{
                                key: "sometimes",
                                label_en: "Now and then",
                                label_el: "Περιστασιακά"
                              },
                              %{key: "weekly", label_en: "Every week", label_el: "Κάθε εβδομάδα"},
                              %{key: "daily", label_en: "Every day", label_el: "Κάθε μέρα"}
                            ]
                          }
                        }
                      )

  # The pregnancy questions of the client template (9-A).
  @pregnancy_questions [
    %{
      prompt_en: "Are you pregnant or breastfeeding?",
      prompt_el: "Είστε έγκυος ή θηλάζετε;",
      question_type: "single_choice",
      source_key: "pregnancy",
      options: [
        %{key: "no", label_en: "No", label_el: "Όχι"},
        %{key: "pregnant", label_en: "Pregnant", label_el: "Έγκυος"},
        %{key: "breastfeeding", label_en: "Breastfeeding", label_el: "Θηλάζω"}
      ]
    },
    %{
      prompt_en: "If you are pregnant: how many weeks?",
      prompt_el: "Αν είστε έγκυος: πόσες εβδομάδες;",
      question_type: "value",
      value_kind: "number",
      source_key: "pregnancy_weeks"
    }
  ]

  def seed_defaults do
    if list_questions("client_default") == [] do
      Fields.detail_entries()
      |> Enum.with_index()
      |> Enum.each(fn {{key, en, el}, idx} ->
        %{
          scope: "client_default",
          prompt_en: en,
          prompt_el: el,
          question_type: "value",
          value_kind: "text",
          position: idx,
          source_key: key,
          active: true
        }
        |> Map.merge(Map.get(@template_overrides, key, %{}))
        |> create_question()
      end)

      # 9-A: the pregnancy questions (existing databases get them from
      # migration 20261211210000).
      base = length(Fields.detail_entries())

      @pregnancy_questions
      |> Enum.with_index()
      |> Enum.each(fn {q, i} ->
        q
        |> Map.merge(%{scope: "client_default", position: base + i, active: true})
        |> create_question()
      end)
    end

    heal_default_prompts_el()
    :ok
  end

  # Earlier seeds set `prompt_el` to the English label, so the client onboarding
  # questionnaire rendered English even in `el`. Backfill the real Greek — on the
  # `"client_default"` template *and* every nutritionist's `"client"` snapshot —
  # from `Fields` by `source_key`, but only where the Greek prompt is still blank
  # or identical to the English one, so a prompt a nutritionist actually
  # translated is never clobbered. Idempotent (a no-op once healed).
  defp heal_default_prompts_el do
    # "age" left `Fields` (it is a structured intake column) but older templates
    # still carry the question.
    labels_by_key =
      Fields.detail_entries()
      |> Map.new(fn {k, en, el} -> {k, {en, el}} end)
      |> Map.put("age", {"Age", "Ηλικία"})

    Question
    |> where([q], q.scope in ["client_default", "client"])
    |> Repo.all()
    |> Enum.each(fn q ->
      {en, el} = Map.get(labels_by_key, q.source_key, {nil, nil})

      # Only while the English is still the template's: a question the
      # nutritionist reworded, or wrote themselves under the same key, keeps
      # its own wording.
      if is_binary(el) and template_english?(q.prompt_en, en) and
           q.prompt_el in [nil, "", q.prompt_en] and q.prompt_el != el do
        update_question(q, %{prompt_el: el})
      end
    end)
  end

  defp template_english?(prompt, en) when is_binary(prompt) and is_binary(en),
    do: String.downcase(String.trim(prompt)) == String.downcase(en)

  defp template_english?(_prompt, _en), do: false

  @doc false
  def slugify(text) do
    text
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/u, "_")
    |> String.trim("_")
    |> String.slice(0, 80)
  end
end
