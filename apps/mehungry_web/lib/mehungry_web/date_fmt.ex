defmodule MehungryWeb.DateFmt do
  @moduledoc """
  Dates and times in the reader's language (worklist P2-01).

  `strftime/2` is a drop-in for `Calendar.strftime/2` that follows the current
  Gettext locale. In Greek it

    * uses Greek month and weekday names, with the month in the genitive when it
      follows a day number ("5 Δεκεμβρίου 2026") and in the nominative when it
      stands alone ("Δεκέμβριος 2026");
    * puts the day before the month: the English formats used in the app
      ("%b %d, %Y", "%a, %b %d", …) are rewritten to their Greek order
      ("%-d %b %Y", "%a %-d %b", …).

  **One date format per kind (worklist 5-H).** The app grew many ways to
  write the same date ("07/12/2026", "Dec 05, 2026", "Thu, Dec 10" on one
  screen). Every format is first mapped to the one form of its kind, day first
  in both languages:

    * a date — "5 Dec 2026" / "5 Δεκ 2026" (`%-d %b %Y`)
    * a day of the year — "5 Dec" / "5 Δεκ" (`%-d %b`)
    * a day of the week — "Sat 5 Dec" / "Σάβ 5 Δεκ" (`%a %-d %b`)
    * written out — "Saturday 5 December 2026" / "Σάββατο 5 Δεκεμβρίου 2026"

  with ", 09:00" or " · 09:00" kept where a time follows. Formats that are not
  a date (`"%H:%M"`, `"%B %Y"`, `"%a"`) are left alone. Pass `locale` explicitly
  where there is no Gettext process locale (emails, workers).
  """

  # Every date format in use → the one form of its kind.
  @canonical %{
    "%b %d, %Y" => "%-d %b %Y",
    "%b %-d, %Y" => "%-d %b %Y",
    "%B %-d, %Y" => "%-d %b %Y",
    "%B %d, %Y" => "%-d %b %Y",
    "%d/%m/%Y" => "%-d %b %Y",
    "%-d %b %Y" => "%-d %b %Y",
    "%b %d" => "%-d %b",
    "%b %-d" => "%-d %b",
    "%d/%m" => "%-d %b",
    "%a, %b %d" => "%a %-d %b",
    "%a, %b %-d" => "%a %-d %b",
    "%a %b %-d" => "%a %-d %b",
    "%a %b %-d, %H:%M" => "%a %-d %b, %H:%M",
    "%b %d, %H:%M" => "%-d %b, %H:%M",
    "%b %d, %Y · %H:%M" => "%-d %b %Y · %H:%M",
    "%A %b %-d, %Y · %H:%M" => "%A %-d %b %Y · %H:%M",
    "%A, %B %-d, %Y" => "%A %-d %B %Y",
    "%A, %b %-d, %Y" => "%A %-d %B %Y",
    "%A, %B %-d" => "%A %-d %B",
    "%A, %b %-d" => "%A %-d %B",
    "%A, %B %-d, %Y · %H:%M" => "%A %-d %B %Y · %H:%M"
  }

  @doc "The one form of `format`'s kind (see the moduledoc); unknown formats as they are."
  def canonical(format), do: Map.get(@canonical, format, format)

  @months_el {"Ιανουάριος", "Φεβρουάριος", "Μάρτιος", "Απρίλιος", "Μάιος", "Ιούνιος", "Ιούλιος",
              "Αύγουστος", "Σεπτέμβριος", "Οκτώβριος", "Νοέμβριος", "Δεκέμβριος"}

  @months_gen_el {"Ιανουαρίου", "Φεβρουαρίου", "Μαρτίου", "Απριλίου", "Μαΐου", "Ιουνίου",
                  "Ιουλίου", "Αυγούστου", "Σεπτεμβρίου", "Οκτωβρίου", "Νοεμβρίου", "Δεκεμβρίου"}

  @months_short_el {"Ιαν", "Φεβ", "Μαρ", "Απρ", "Μαΐ", "Ιουν", "Ιουλ", "Αυγ", "Σεπ", "Οκτ", "Νοε",
                    "Δεκ"}

  @days_el {"Δευτέρα", "Τρίτη", "Τετάρτη", "Πέμπτη", "Παρασκευή", "Σάββατο", "Κυριακή"}
  @days_short_el {"Δευ", "Τρί", "Τετ", "Πέμ", "Παρ", "Σάβ", "Κυρ"}

  # English format → the same information in Greek word order.
  @greek_order %{
    "%b %d, %Y" => "%-d %b %Y",
    "%b %-d, %Y" => "%-d %b %Y",
    "%B %-d, %Y" => "%-d %B %Y",
    "%B %d, %Y" => "%-d %B %Y",
    "%b %d" => "%-d %b",
    "%b %-d" => "%-d %b",
    "%b %d, %Y · %H:%M" => "%-d %b %Y · %H:%M",
    "%b %d, %H:%M" => "%-d %b, %H:%M",
    "%A %b %-d, %Y · %H:%M" => "%A %-d %b %Y · %H:%M",
    "%A, %b %-d, %Y" => "%A %-d %b %Y",
    "%A, %B %-d, %Y" => "%A %-d %B %Y",
    "%A, %B %-d" => "%A %-d %B",
    "%A, %b %-d" => "%A %-d %b",
    "%a %b %-d, %H:%M" => "%a %-d %b, %H:%M",
    "%a, %b %d" => "%a %-d %b",
    "%a, %b %-d" => "%a %-d %b",
    "%a %b %-d" => "%a %-d %b"
  }

  @doc "The current UI language (`\"el\"` or `\"en\"`)."
  def locale, do: Gettext.get_locale(MehungryWeb.Gettext)

  @doc """
  `Calendar.strftime/2` in the reader's language. `nil` stays `nil`, so it can
  be used directly on optional fields.
  """
  def strftime(at, format, locale \\ nil)
  def strftime(nil, _format, _locale), do: nil

  def strftime(at, format, locale) do
    format = canonical(format)

    if (locale || locale()) == "el",
      do: Calendar.strftime(at, greek_format(format), greek_names(format)),
      else: Calendar.strftime(at, format)
  end

  @doc "A short date: \"5 Dec 2026\" / \"5 Δεκ 2026\"."
  def short(date, locale \\ nil), do: strftime(date, "%b %-d, %Y", locale)

  @doc "A long date: \"Saturday 5 December 2026\" / \"Σάββατο 5 Δεκεμβρίου 2026\"."
  def long(date, locale \\ nil), do: strftime(date, "%A, %B %-d, %Y", locale)

  @doc "A day within the week: \"Sat 5 Dec\" / \"Σάβ 5 Δεκ\"."
  def day(date, locale \\ nil), do: strftime(date, "%a, %b %-d", locale)

  defp greek_format(format), do: Map.get(@greek_order, format, format)

  defp greek_names(format) do
    full_months =
      if String.match?(greek_format(format), ~r/%-?d.*%B/), do: @months_gen_el, else: @months_el

    [
      month_names: &elem(full_months, &1 - 1),
      abbreviated_month_names: &elem(@months_short_el, &1 - 1),
      day_of_week_names: &elem(@days_el, &1 - 1),
      abbreviated_day_of_week_names: &elem(@days_short_el, &1 - 1)
    ]
  end
end
