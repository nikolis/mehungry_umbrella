defmodule Mehungry.Repo.Migrations.HealQuestionnaireGreekPrompts do
  use Ecto.Migration

  # Worklist 5-C: the seeded client questionnaire (`"client_default"` and every
  # nutritionist's `"client"` copy) still showed English prompts in Greek where
  # `prompt_el` was blank or a copy of the English. `Onboarding.seed_defaults/0`
  # heals this, but only when run by hand. This fills the Greek from
  # `DietaryHistory.Fields` (plus "Age", no longer in that list) — only where the
  # Greek is blank or equal to the English, so a prompt a nutritionist translated
  # is never overwritten.
  def up do
    execute("""
    UPDATE onboarding_questions AS q
    SET prompt_el = v.el, updated_at = now()
    FROM (VALUES
        ('reason_for_visit', 'Αιτία προσέλευσης'),
        ('marital_status', 'Οικογενειακή κατάσταση'),
        ('weight_fluctuations', 'Διακυμάνσεις βάρους'),
        ('milestone_events', 'Γεγονότα-σταθμοί'),
        ('past_attempts', 'Προηγούμενες προσπάθειες'),
        ('family_weight_history', 'Οικογενειακό ιστορικό βάρους'),
        ('hereditary_conditions', 'Κληρονομικά νοσήματα'),
        ('gi_function', 'Γαστρεντερική λειτουργία'),
        ('medications', 'Φάρμακα'),
        ('blood_biochem', 'Βιοχημική αίματος'),
        ('thyroid_tests', 'Εξετάσεις θυρεοειδούς'),
        ('gynecological_history', 'Γυναικολογικό ιστορικό'),
        ('allergies', 'Αλλεργίες'),
        ('alcohol', 'Αλκοόλ'),
        ('fluids', 'Υγρά'),
        ('smoking', 'Κάπνισμα'),
        ('sleep', 'Ύπνος'),
        ('physical_activity', 'Φυσική δραστηριότητα'),
        ('food_intolerances', 'Τροφικές δυσανεξίες'),
        ('food_aversions', 'Τροφικές απέχθειες'),
        ('special_eating_habits', 'Ιδιαίτερες διατροφικές συνήθειες'),
        ('unconscious_eating', 'Ασυνείδητη κατανάλωση'),
        ('emotional_overeating', 'Συναισθηματική υπερφαγία'),
        ('overconsumption', 'Υπερκατανάλωση'),
        ('expectations_assessment', 'Αξιολόγηση προσδοκιών'),
        ('reason_justification', 'Αιτιολόγηση προσέλευσης'),
        ('observations', 'Παρατηρήσεις'),
        ('notes', 'Σημειώσεις'),
        ('age', 'Ηλικία')
    ) AS v(source_key, el)
    WHERE q.source_key = v.source_key
      AND q.scope IN ('client_default', 'client')
      AND (q.prompt_el IS NULL OR q.prompt_el = '' OR q.prompt_el = q.prompt_en)
    """)
  end

  def down, do: :ok
end
