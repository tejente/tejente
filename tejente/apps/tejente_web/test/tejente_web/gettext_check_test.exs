defmodule TejenteWeb.GettextCheckTest do
  # I18N5: what `mix gettext.check` decides, on files in memory; the task itself runs in CI.
  use ExUnit.Case, async: true

  alias Mix.Tasks.Gettext.Check

  @po """
  msgid ""
  msgstr ""
  "Language: es\\n"

  msgid "Hello"
  msgstr "Hola"

  msgid "Bye"
  msgstr ""
  """

  test "I18N5 only the apps that depend on gettext are extracted" do
    deps = %{
      shared: [],
      web: [{:phoenix, "~> 1.8"}, {:gettext, "~> 1.0"}],
      mail: [{:gettext, "~> 1.0", only: :test}, {:shared, in_umbrella: true}],
      ctx: [{:shared, in_umbrella: true}]
    }

    assert Check.with_gettext(deps) == [:mail, :web]
  end

  test "I18N5 an unchanged set of files is clean" do
    files = %{"priv/gettext/default.pot" => "a", "priv/gettext/es/LC_MESSAGES/default.po" => "b"}
    assert Check.changed(files, files) == []
  end

  test "I18N5 a file that extraction changed, created or removed is reported" do
    before = %{"priv/gettext/default.pot" => "a", "priv/gettext/old.pot" => "x"}
    after_extract = %{"priv/gettext/default.pot" => "a+", "priv/gettext/new.pot" => "n"}

    assert [one, two, three] = Check.changed(before, after_extract)
    assert one =~ "default.pot"
    assert two =~ "new.pot"
    assert three =~ "old.pot"
  end

  test "I18N5 an empty msgstr in a translated language is reported" do
    assert [problem] = Check.untranslated(%{"priv/gettext/es/LC_MESSAGES/default.po" => @po})
    assert problem =~ "Bye"
  end

  test "I18N5 the source language and templates need no translation" do
    assert [] = Check.untranslated(%{"priv/gettext/en/LC_MESSAGES/default.po" => @po})
    assert [] = Check.untranslated(%{"priv/gettext/default.pot" => @po})
  end

  test "I18N5 a fuzzy translation counts as missing" do
    po = """
    msgid ""
    msgstr ""

    #, fuzzy
    msgid "Hello"
    msgstr "Hola?"
    """

    assert [_] = Check.untranslated(%{"apps/web/priv/gettext/fr/LC_MESSAGES/default.po" => po})
  end

  test "I18N5 a plural with an empty form is reported" do
    po = """
    msgid ""
    msgstr ""
    "Plural-Forms: nplurals=2; plural=(n != 1);\\n"

    msgid "one"
    msgid_plural "many"
    msgstr[0] "uno"
    msgstr[1] ""
    """

    assert [_] = Check.untranslated(%{"priv/gettext/es/LC_MESSAGES/default.po" => po})
  end
end
