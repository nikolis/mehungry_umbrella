# Features

Functional features — the value we deliver to customers (nutritionists + normal
users). These docs describe *what* the product does for people and the principles
behind it. How it's built lives in [`../implementation/`](../implementation/);
how it's surfaced lives in [`../growth/`](../growth/).

- [`product_foundation.md`](product_foundation.md) — **start here.** Purpose, audience, positioning, non-negotiable principles.
- [`normal_user.md`](normal_user.md) — consumer persona and journey.
- [`nutritionist.md`](nutritionist.md) — professional-nutritionist persona, the product's lead audience.
- [`meal_blueprints.md`](meal_blueprints.md) · [`meal_blueprints_diet_pattern_accuracy.md`](meal_blueprints_diet_pattern_accuracy.md) — meal-plan drafting feature.
- [`recipe_macro_adapter.md`](recipe_macro_adapter.md) — rescaling a recipe's protein/carb/fat ingredients to a person's calorie + macro split, saved as a private copy (recipe page, mobile API, nutritionist client calendar).
- [`shared_basket.md`](shared_basket.md) — sharing a shopping list with other people (invitations, roles, live updates).
- [`subscriptions_billing.md`](subscriptions_billing.md) — tiers and pricing (customer-facing; Stripe mechanics are detailed in `../implementation/professionals/payments/`).
- [`appearance_light_dark.md`](appearance_light_dark.md) — light / dark theme switch (sidebar toggle, Appearance on /profile); dark default, admin locked dark.

## professionals/
Feature intent for the nutritionist workspace. Mechanics (payments, integrations,
status) are in [`../implementation/professionals/`](../implementation/professionals/).

- [`professional_profiles.md`](professionals/professional_profiles.md)
- [`appointments_booking.md`](professionals/appointments_booking.md)
- [`articles.md`](professionals/articles.md)
- [`client_records.md`](professionals/client_records.md)
- [`workspace_usability_worklist.md`](professionals/workspace_usability_worklist.md) — **to-do list** from the 2026-12-04 usability test (must-fix before charging → clinical-paper re-skin → later)
- [`workspace_usability_handover.md`](professionals/workspace_usability_handover.md) — where that work stands (branch, commits, what's open, how to ship and test it)
