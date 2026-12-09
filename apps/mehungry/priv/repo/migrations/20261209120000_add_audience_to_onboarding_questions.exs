defmodule Mehungry.Repo.Migrations.AddAudienceToOnboardingQuestions do
  use Ecto.Migration

  # Worklist 5-F: a question is for the client (the questionnaire they fill in)
  # or for the clinician only (never shown to the client). The template's
  # assessment items are the nutritionist's own; Age is a number; smoking and
  # alcohol are choices — on the template and on each nutritionist's copy while
  # the question is still the template's (same English, still a free text).
  def up do
    alter table(:onboarding_questions) do
      add :audience, :string, null: false, default: "client"
    end

    flush()

    execute("""
    UPDATE onboarding_questions
    SET audience = 'clinician', updated_at = now()
    WHERE scope IN ('client_default', 'client')
      AND source_key IN ('observations', 'notes', 'expectations_assessment', 'reason_justification')
      AND lower(btrim(prompt_en)) IN ('observations', 'notes', 'expectations assessment', 'reason justification')
    """)

    execute("""
    UPDATE onboarding_questions
    SET value_kind = 'number', updated_at = now()
    WHERE scope IN ('client_default', 'client') AND source_key = 'age'
      AND question_type = 'value' AND lower(btrim(prompt_en)) = 'age'
    """)

    execute("""
    UPDATE onboarding_questions
    SET question_type = 'single_choice',
        options = ARRAY[
          '{"key": "no", "label_en": "No", "label_el": "Όχι"}'::jsonb,
          '{"key": "yes", "label_en": "Yes", "label_el": "Ναι"}'::jsonb,
          '{"key": "former", "label_en": "Used to", "label_el": "Παλαιότερα"}'::jsonb
        ],
        updated_at = now()
    WHERE scope IN ('client_default', 'client') AND source_key = 'smoking'
      AND question_type = 'value' AND lower(btrim(prompt_en)) = 'smoking'
    """)

    execute("""
    UPDATE onboarding_questions
    SET question_type = 'single_choice',
        options = ARRAY[
          '{"key": "never", "label_en": "Never", "label_el": "Ποτέ"}'::jsonb,
          '{"key": "sometimes", "label_en": "Now and then", "label_el": "Περιστασιακά"}'::jsonb,
          '{"key": "weekly", "label_en": "Every week", "label_el": "Κάθε εβδομάδα"}'::jsonb,
          '{"key": "daily", "label_en": "Every day", "label_el": "Κάθε μέρα"}'::jsonb
        ],
        updated_at = now()
    WHERE scope IN ('client_default', 'client') AND source_key = 'alcohol'
      AND question_type = 'value' AND lower(btrim(prompt_en)) = 'alcohol'
    """)
  end

  def down do
    alter table(:onboarding_questions) do
      remove :audience
    end
  end
end
