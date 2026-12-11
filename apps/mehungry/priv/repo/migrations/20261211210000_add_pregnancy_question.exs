defmodule Mehungry.Repo.Migrations.AddPregnancyQuestion do
  use Ecto.Migration

  # 9-A step 5: "Are you pregnant or breastfeeding?" and "How many weeks?" join
  # the client questionnaire — once, here, on the admin template and on every
  # nutritionist's own copy that doesn't have them. (`seed_defaults/0` only
  # seeds an empty template, and `ensure_client_questions/1` only copies it for
  # a nutritionist with no questions yet, so neither reaches existing
  # practices; doing it on every deploy would bring back a deleted question.)
  # Plain SQL: no app code in a migration.

  @choice_options ~s|ARRAY['{"key": "no", "label_en": "No", "label_el": "Όχι"}', '{"key": "pregnant", "label_en": "Pregnant", "label_el": "Έγκυος"}', '{"key": "breastfeeding", "label_en": "Breastfeeding", "label_el": "Θηλάζω"}']::jsonb[]|

  @questions [
    {"pregnancy", "Are you pregnant or breastfeeding?", "Είστε έγκυος ή θηλάζετε;",
     "single_choice", "text", @choice_options},
    {"pregnancy_weeks", "If you are pregnant: how many weeks?",
     "Αν είστε έγκυος: πόσες εβδομάδες;", "value", "number", "ARRAY[]::jsonb[]"}
  ]

  def up do
    for {key, en, el, type, kind, options} <- @questions do
      # The admin template (only when it exists; a fresh DB gets it from the seed).
      execute("""
      INSERT INTO onboarding_questions
        (scope, professional_id, prompt_en, prompt_el, question_type, value_kind, required,
         position, active, source_key, audience, options, inserted_at, updated_at)
      SELECT 'client_default', NULL, '#{en}', '#{el}', '#{type}', '#{kind}', false,
             (SELECT MAX(position) FROM onboarding_questions
               WHERE scope = 'client_default' AND professional_id IS NULL) + 1,
             true, '#{key}', 'client', #{options}, now(), now()
      WHERE EXISTS (SELECT 1 FROM onboarding_questions
                     WHERE scope = 'client_default' AND professional_id IS NULL)
        AND NOT EXISTS (SELECT 1 FROM onboarding_questions
                         WHERE scope = 'client_default' AND professional_id IS NULL
                           AND source_key = '#{key}')
      """)

      # Every nutritionist's own copy that lacks it, at the end of their list.
      execute("""
      INSERT INTO onboarding_questions
        (scope, professional_id, prompt_en, prompt_el, question_type, value_kind, required,
         position, active, source_key, audience, options, inserted_at, updated_at)
      SELECT 'client', p.professional_id, '#{en}', '#{el}', '#{type}', '#{kind}', false,
             p.max_position + 1, true, '#{key}', 'client', #{options}, now(), now()
      FROM (SELECT professional_id, MAX(position) AS max_position
              FROM onboarding_questions WHERE scope = 'client'
             GROUP BY professional_id) p
      WHERE NOT EXISTS (SELECT 1 FROM onboarding_questions q
                         WHERE q.scope = 'client' AND q.professional_id = p.professional_id
                           AND q.source_key = '#{key}')
      """)
    end
  end

  def down do
    execute("""
    DELETE FROM onboarding_questions
     WHERE source_key IN ('pregnancy', 'pregnancy_weeks') AND scope IN ('client_default', 'client')
    """)
  end
end
