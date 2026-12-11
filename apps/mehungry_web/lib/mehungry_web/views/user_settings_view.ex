defmodule MehungryWeb.UserSettingsView do
  use MehungryWeb, :view

  def label_class, do: "block text-sm text-parchment-dim mb-1"

  def input_class,
    do:
      "w-full rounded-lg bg-ink-panel2 border border-ink-panel2 text-parchment px-3 py-2.5 " <>
        "focus:border-paprika focus:outline-none"

  def error_class, do: "mt-1 text-xs text-red-400 empty:hidden"

  def button_class,
    do:
      "bg-paprika hover:bg-paprika-soft text-ink font-semibold px-4 py-2.5 rounded-lg transition"
end
