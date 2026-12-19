defmodule TejenteWeb.FormatTest do
  # I18N4: dates and numbers as the active language writes them.
  use ExUnit.Case, async: true

  alias TejenteWeb.Format

  @date ~D[2026-12-07]
  @at ~U[2026-12-17 18:05:00Z]

  test "I18N4 a date is written month first in en and day first in es" do
    assert Format.date(@date, "en") == "Dec 7, 2026"
    assert Format.date(@date, "es") == "7 dic 2026"
  end

  test "I18N4 a datetime has a 12 hour clock in en and a 24 hour clock in es" do
    assert Format.datetime(@at, "en") == "Dec 17, 2026, 6:05 PM"
    assert Format.datetime(@at, "es") == "17 dic 2026, 18:05"
    assert Format.datetime(~N[2026-12-17 00:30:00], "en") == "Dec 17, 2026, 12:30 AM"
    assert Format.datetime(~N[2026-12-17 12:30:00], "en") == "Dec 17, 2026, 12:30 PM"
  end

  test "I18N4 numbers use the separators of the language" do
    assert Format.number(1_234_567, "en") == "1,234,567"
    assert Format.number(1_234_567, "es") == "1.234.567"
    assert Format.number(1234.5, "en") == "1,234.5"
    assert Format.number(1234.5, "es") == "1.234,5"
    assert Format.number(1234.5678, "es") == "1.234,57"
    assert Format.number(12.0, "es") == "12"
    assert Format.number(-1234, "en") == "-1,234"
    assert Format.number(-0.5, "es") == "-0,5"
    assert Format.number(999, "es") == "999"
  end

  test "I18N4 a fixed number of decimals keeps its zeros, for money" do
    assert Format.fixed(1234.5, 4, "en") == "1,234.5000"
    assert Format.fixed(1234.5, 4, "es") == "1.234,5000"
    assert Format.fixed(-0.002, 3, "es") == "-0,002"
    assert Format.fixed(18.0, 0, "en") == "18"
  end

  test "I18N4 nothing is written for nil, and an unknown language is written as en" do
    assert Format.date(nil, "es") == ""
    assert Format.number(nil, "es") == ""
    assert Format.date(@date, "xx") == "Dec 7, 2026"
  end

  test "I18N4 the language of the process is the default" do
    Gettext.put_locale(TejenteWeb.Gettext, "es")
    assert Format.date(@date) == "7 dic 2026"
    assert Format.number(1234.5) == "1.234,5"
    Gettext.put_locale(TejenteWeb.Gettext, "en")
    assert Format.date(@date) == "Dec 7, 2026"
  end
end
