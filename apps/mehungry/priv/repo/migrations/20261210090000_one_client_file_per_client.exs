defmodule Mehungry.Repo.Migrations.OneClientFilePerClient do
  @moduledoc """
  Worklist 6-N: one client file per nutritionist + client.

  Duplicates existed (production: practice 2 / user 1, two files created six
  minutes apart — the CSV importer always inserted a new file). Everything reads
  the newest file, so whatever was on an older one was silently ignored.

  Each set of duplicates is merged into its newest file (what every page
  already showed): visits, intakes, food notes, condition links and
  questionnaire answers move over; empty fields are filled from the older file
  and allergy codes are united. Then a unique index stops it happening again.
  """
  use Ecto.Migration

  # The merge, as SQL only (no app code, which may change later). Public so
  # the test can run it against real duplicates.
  @statements [
    """
    CREATE TEMP TABLE pc_merge ON COMMIT DROP AS
    SELECT id AS old_id, keep_id FROM (
      SELECT id,
             first_value(id) OVER (
               PARTITION BY professional_id, user_id
               ORDER BY inserted_at DESC, id DESC
             ) AS keep_id
      FROM professional_clients
    ) t
    WHERE id <> keep_id
    """,
    """
      UPDATE client_intakes c SET professional_client_id = m.keep_id
      FROM pc_merge m WHERE c.professional_client_id = m.old_id
    """,
    """
      UPDATE consultation_notes c SET professional_client_id = m.keep_id
      FROM pc_merge m WHERE c.professional_client_id = m.old_id
    """,
    """
      UPDATE client_food_preference_notes c SET professional_client_id = m.keep_id
      FROM pc_merge m WHERE c.professional_client_id = m.old_id
    """,
    """
    DELETE FROM professional_client_conditions c
    USING pc_merge m
    WHERE c.professional_client_id = m.old_id
      AND EXISTS (
        SELECT 1 FROM professional_client_conditions k
        WHERE k.professional_client_id = m.keep_id AND k.condition_id = c.condition_id
      )
    """,
    """
    UPDATE professional_client_conditions c SET professional_client_id = m.keep_id
    FROM pc_merge m WHERE c.professional_client_id = m.old_id
    """,
    """
    DELETE FROM onboarding_answers a
    USING pc_merge m
    WHERE a.subject_type = 'professional_client' AND a.subject_id = m.old_id
      AND EXISTS (
        SELECT 1 FROM onboarding_answers k
        WHERE k.subject_type = 'professional_client' AND k.subject_id = m.keep_id
          AND k.question_id = a.question_id
      )
    """,
    """
    UPDATE onboarding_answers a SET subject_id = m.keep_id
    FROM pc_merge m
    WHERE a.subject_type = 'professional_client' AND a.subject_id = m.old_id
    """,
    """
    UPDATE professional_clients k SET
      date_of_birth = COALESCE(k.date_of_birth, o.date_of_birth),
      email = COALESCE(NULLIF(k.email, ''), o.email),
      phone = COALESCE(NULLIF(k.phone, ''), o.phone),
      address = COALESCE(NULLIF(k.address, ''), o.address),
      postal_code = COALESCE(NULLIF(k.postal_code, ''), o.postal_code),
      work_schedule = COALESCE(NULLIF(k.work_schedule, ''), o.work_schedule),
      dietary_phase = COALESCE(k.dietary_phase, o.dietary_phase),
      allergy_notes = CASE
        WHEN COALESCE(k.allergy_notes, '') = '' THEN o.allergy_notes
        WHEN COALESCE(o.allergy_notes, '') = '' OR o.allergy_notes = k.allergy_notes
          THEN k.allergy_notes
        ELSE k.allergy_notes || '; ' || o.allergy_notes
      END,
      allergens = ARRAY(SELECT DISTINCT unnest(k.allergens || o.allergens)),
      intolerances = ARRAY(SELECT DISTINCT unnest(k.intolerances || o.intolerances)),
      allergy_dismissed = ARRAY(SELECT DISTINCT unnest(k.allergy_dismissed || o.allergy_dismissed)),
      exchange_plan = CASE WHEN k.exchange_plan = '{}'::jsonb THEN o.exchange_plan ELSE k.exchange_plan END,
      exchange_meals = CASE WHEN k.exchange_meals = '{}'::jsonb THEN o.exchange_meals ELSE k.exchange_meals END
    FROM pc_merge m JOIN professional_clients o ON o.id = m.old_id
    WHERE k.id = m.keep_id
    """,
    """
    DELETE FROM professional_clients p USING pc_merge m WHERE p.id = m.old_id
    """
  ]

  def statements, do: @statements

  def up do
    Enum.each(@statements, &execute/1)

    create unique_index(:professional_clients, [:professional_id, :user_id],
             name: :professional_clients_professional_id_user_id_index
           )
  end

  def down do
    drop_if_exists index(:professional_clients, [:professional_id, :user_id],
                     name: :professional_clients_professional_id_user_id_index
                   )
  end
end
