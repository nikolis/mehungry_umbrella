defmodule MehungryWeb.UserTwoFactorSettingsView do
  use MehungryWeb, :view

  defdelegate label_class, to: MehungryWeb.UserSettingsView
  defdelegate input_class, to: MehungryWeb.UserSettingsView
  defdelegate button_class, to: MehungryWeb.UserSettingsView
end
