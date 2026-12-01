defmodule MehungryWeb.GettextCatalogTest do
  @moduledoc """
  Guards the Greek catalog against the two ways it has gone wrong before:

    * `fuzzy` entries — `mix gettext.merge` guesses a translation by string
      similarity and Gettext serves the guess ("Cook" was shown as "Cookies",
      "High" as "Ύψος", "%{count} steps" as "%{count} προϊόντα").
    * empty `msgstr` — the page falls back to English.

  Add new msgids to the `.po`/`.pot` files by hand, with their translation.
  """
  use ExUnit.Case, async: true

  alias Expo.Message

  @po Path.expand("../../priv/gettext/el/LC_MESSAGES/default.po", __DIR__)

  setup_all do
    %{messages: Expo.PO.parse_file!(@po).messages}
  end

  test "the Greek catalog has no fuzzy entries", %{messages: messages} do
    fuzzy = for m <- messages, Message.has_flag?(m, "fuzzy"), do: msgid(m)
    assert fuzzy == []
  end

  test "the Greek catalog has no untranslated entries", %{messages: messages} do
    empty = for m <- messages, untranslated?(m), do: msgid(m)
    assert empty == []
  end

  defp msgid(m), do: IO.iodata_to_binary(m.msgid)

  defp untranslated?(%Message.Singular{msgstr: msgstr}), do: blank?(msgstr)

  defp untranslated?(%Message.Plural{msgstr: msgstr}),
    do: map_size(msgstr) == 0 or Enum.any?(msgstr, fn {_form, str} -> blank?(str) end)

  defp blank?(str), do: str |> IO.iodata_to_binary() |> String.trim() == ""
end
