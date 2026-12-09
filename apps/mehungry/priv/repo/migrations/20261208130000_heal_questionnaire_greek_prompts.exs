defmodule Mehungry.Repo.Migrations.HealQuestionnaireGreekPrompts do
  use Ecto.Migration

  # Worklist 5-C: the seeded client questionnaire (`"client_default"` and every
  # nutritionist's `"client"` copy) still showed English prompts in Greek where
  # `prompt_el` was blank or a copy of the English. `Onboarding.seed_defaults/0`
  # heals this, but only when run by hand. This fills the Greek from
  # `DietaryHistory.Fields` (plus "Age", no longer in that list) — only where the
  # Greek is blank or equal to the English, so a prompt a nutritionist translated
  # is never overwritten, and only where the English is still the template's, so
  # a question the nutritionist reworded (or wrote themselves under the same
  # key) keeps its own wording.
  def up do
    execute("""
    UPDATE onboarding_questions AS q
    SET prompt_el = v.el, updated_at = now()
    FROM (VALUES
        ('reason_for_visit', 'Reason for visit', 'Αιτία προσέλευσης'),
        ('marital_status', 'Marital status', 'Οικογενειακή κατάσταση'),
        ('weight_fluctuations', 'Weight fluctuations', 'Διακυμάνσεις βάρους'),
        ('milestone_events', 'Milestone events', 'Γεγονότα-σταθμοί'),
        ('past_attempts', 'Past attempts', 'Προηγούμενες προσπάθειες'),
        ('family_weight_history', 'Family weight history', 'Οικογενειακό ιστορικό βάρους'),
        ('hereditary_conditions', 'Hereditary conditions', 'Κληρονομικά νοσήματα'),
        ('gi_function', 'GI function', 'Γαστρεντερική λειτουργία'),
        ('medications', 'Medications', 'Φάρμακα'),
        ('blood_biochem', 'Blood biochemistry', 'Βιοχημική αίματος'),
        ('thyroid_tests', 'Thyroid tests', 'Εξετάσεις θυρεοειδούς'),
        ('gynecological_history', 'Gynecological history', 'Γυναικολογικό ιστορικό'),
        ('allergies', 'Allergies', 'Αλλεργίες'),
        ('alcohol', 'Alcohol', 'Αλκοόλ'),
        ('fluids', 'Fluids', 'Υγρά'),
        ('smoking', 'Smoking', 'Κάπνισμα'),
        ('sleep', 'Sleep', 'Ύπνος'),
        ('physical_activity', 'Physical activity', 'Φυσική δραστηριότητα'),
        ('food_intolerances', 'Food intolerances', 'Τροφικές δυσανεξίες'),
        ('food_aversions', 'Food aversions', 'Τροφικές απέχθειες'),
        ('special_eating_habits', 'Special eating habits', 'Ιδιαίτερες διατροφικές συνήθειες'),
        ('unconscious_eating', 'Unconscious eating', 'Ασυνείδητη κατανάλωση'),
        ('emotional_overeating', 'Emotional overeating', 'Συναισθηματική υπερφαγία'),
        ('overconsumption', 'Overconsumption', 'Υπερκατανάλωση'),
        ('expectations_assessment', 'Expectations assessment', 'Αξιολόγηση προσδοκιών'),
        ('reason_justification', 'Reason justification', 'Αιτιολόγηση προσέλευσης'),
        ('observations', 'Observations', 'Παρατηρήσεις'),
        ('notes', 'Notes', 'Σημειώσεις'),
        ('age', 'Age', 'Ηλικία')
    ) AS v(source_key, en, el)
    WHERE q.source_key = v.source_key
      AND q.scope IN ('client_default', 'client')
      AND lower(btrim(q.prompt_en)) = lower(v.en)
      AND (q.prompt_el IS NULL OR q.prompt_el = '' OR q.prompt_el = q.prompt_en)
    """)
  end

  def down, do: :ok
end
