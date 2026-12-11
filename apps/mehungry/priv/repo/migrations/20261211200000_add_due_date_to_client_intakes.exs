defmodule Mehungry.Repo.Migrations.AddDueDateToClientIntakes do
  use Ecto.Migration

  # 9-A: the expected date of delivery, so a pregnancy can be dated without
  # weeks and the file leaves pregnancy mode on its own after it.
  def change do
    alter table(:client_intakes) do
      add :due_date, :date
    end
  end
end
