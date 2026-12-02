defmodule Mehungry.Repo.Migrations.AddSourceImageToRecipeSocialGraphics do
  use Ecto.Migration

  # The recipe cover photo a share graphic was composited from. A graphic whose
  # source no longer matches the recipe's current cover is out of date (the cover
  # was replaced or regenerated since). NULL for graphics made before this.
  def change do
    alter table(:recipe_social_graphics) do
      add :source_image_url, :text
    end
  end
end
