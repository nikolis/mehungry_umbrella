# Seeds a FICTIONAL demo practice into the local dev database, for landing-page
# screenshots. Every person here is invented.
alias Mehungry.{Accounts, Professionals, Repo, Subscriptions}
alias Mehungry.Professionals.{Anthropometrics, CalorieBand, PlanDrafts}
import Ecto.Query

email = "demo.practice@example.com"
if Accounts.get_user_by_email(email), do: (IO.puts("already seeded"); System.halt(0))

{:ok, pro} = Accounts.register_user(%{email: email, password: "demo-practice-2026!", name: "Sarah Murphy"})
Repo.update_all(from(u in Accounts.User, where: u.id == ^pro.id), set: [confirmed_at: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)])
{:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})

{:ok, _profile} =
  Professionals.create_professional_profile(%{
    user_id: pro.id, display_name: "Sarah Murphy", specialization: "Clinical Dietitian",
    city: "Dublin", region: "Leinster", registration_body: "CORU", registration_number: "DI012345",
    bio: "Clinical dietitian working with gut health and inflammatory bowel disease.",
    timezone: "Europe/Dublin", is_public: false
  })

IO.inspect(Anthropometrics.sex_values(), label: "sex")
IO.inspect(Anthropometrics.activity_values(), label: "activity")
IO.inspect(CalorieBand.goal_type_values(), label: "goal")
IO.inspect(Mehungry.History.MealType.ordered(), label: "meal types")

today = Date.utc_today()
clients = [
  {"Aoife Byrne", 34, 1.66, [84.6, 83.1, 81.9, 80.7, 79.8, 78.4], [23]},
  {"Liam Walsh", 47, 1.80, [96.0, 95.2, 94.1], [11, 112]},
  {"Niamh Kelly", 29, 1.70, [58.2, 58.9], [56]}
]

records =
  for {name, age, height, weights, condition_ids} <- clients do
    {:ok, %{user: user}} = Professionals.create_managed_client(pro.id, name)
    {:ok, record} = Professionals.ensure_client_record(pro.id, user)
    {:ok, record} = Professionals.update_client_record(record, %{full_name: name})
    n = length(weights)
    first = Date.add(today, -21 * n)
    {:ok, _} =
      Professionals.create_intake(%{
        professional_client_id: record.id, assessed_on: first, height_m: height,
        weight_kg: hd(weights), age: age, sex: "female" in Anthropometrics.sex_values() && name != "Liam Walsh" && "female" || hd(Anthropometrics.sex_values() -- ["female"]),
        activity_level: Enum.at(Anthropometrics.activity_values(), 1),
        goal_type: hd(CalorieBand.goal_type_values()),
        goal: "Steady weight loss while keeping symptoms settled"
      })
    weights |> Enum.with_index(1) |> Enum.each(fn {w, i} ->
      {:ok, _} =
        Professionals.create_consultation_note(%{
          professional_client_id: record.id, visit_number: i, visit_date: Date.add(first, 21 * i - 14),
          modality: Enum.at(~w(in_person online in_person), rem(i, 3)), weight_kg: w,
          waist_cm: 96.0 - i * 1.2, body_fat_percentage: 33.5 - i * 0.6,
          body: "Symptoms settled this fortnight. Tolerating oats and cooked vegetables well.",
          todo: "Keep the food diary; reintroduce one raw vegetable serving a day."
        })
    end)
    for cid <- condition_ids, do: Professionals.add_client_condition(record.id, cid)
    {user, record}
  end

{aoife, _} = hd(records)

# Appointments across this and next week
slots = [{1, 9, "Aoife Byrne — follow-up", aoife.id}, {1, 11, "Liam Walsh — follow-up", elem(Enum.at(records, 1), 0).id},
         {2, 10, "Niamh Kelly — review", elem(Enum.at(records, 2), 0).id}, {3, 14, "New client — free intro", nil},
         {6, 9, "Aoife Byrne — follow-up", aoife.id}, {8, 16, "Liam Walsh — follow-up", elem(Enum.at(records, 1), 0).id}]
for {d, h, title, client_id} <- slots do
  at = NaiveDateTime.new!(Date.add(today, d), Time.new!(h, 0, 0))
  {:ok, _} =
    Professionals.create_appointment(%{
      professional_id: pro.id, client_id: client_id, title: title, scheduled_at: at,
      ends_at: NaiveDateTime.add(at, 3600), status: if(client_id, do: "accepted", else: "requested"),
      external_client_name: if(client_id, do: nil, else: "Emma Doyle")
    })
end

# A pending draft for Aoife, from recipes in the local catalogue
r = fn title -> Repo.one!(from x in Mehungry.Food.Recipe, where: x.title == ^title, select: x.id) end
[b1, b2, l1, l2, l3, s1, d1] = Enum.map(["Apple Banana Salad with Peanuts", "Ambrosia", "20-Minute Chicken Creole", "Chicken Salad", "Anytime Pizza", "5 A Day Salad", "Apple Carrot Soup"], r)
types = Mehungry.History.MealType.ordered()
find = fn re -> Enum.find(types, &(to_string(&1) =~ re)) end
{bt, lt, dt} = {find.(~r/reakfast/i), find.(~r/unch/i), find.(~r/inner/i)}
entries =
  for day <- 1..7, {mt, items} <- [
        {bt, [%{recipe_id: Enum.at([b1, b2], rem(day, 2)), part: "main"}]},
        {lt, [%{recipe_id: Enum.at([l1, l2, l3], rem(day, 3)), part: "main"}, %{recipe_id: s1, part: "salad"}]},
        {dt, [%{recipe_id: Enum.at([d1, l2], rem(day, 2)), part: "main"}]}
      ] do
    %{day_index: day, meal_type: mt, items: items}
  end
monday = Date.add(today, 8 - Date.day_of_week(today))
{:ok, draft} = PlanDrafts.save_pending(%{professional_id: pro.id, client_id: aoife.id, start_date: monday, mode: :fill_gaps, entries: entries, summary: "A lower-residue week around 1,800 kcal with cooked vegetables and lean protein."})
IO.inspect({pro.id, aoife.id, draft.id}, label: "pro, client, draft")
