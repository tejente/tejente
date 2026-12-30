defmodule TejenteWeb.OpenFormPrivacyTest do
  # FM69, FM80 (ADR-153): what the default privacy text says, and that what it says of the address is true.
  use ExUnit.Case, async: false

  alias TejenteWeb.{OpenFormHTML, RateWindow}

  @en "What you write in this form is sent to the network “Acme”, which receives it. It is used to handle what you send with this form, and it may be passed on to other systems that the network uses, where this page cannot delete it. This page uses a session cookie, needed to send the form, and keeps a coded form of your network address for up to an hour, to limit how many are sent. To ask for what you sent to be deleted, or for anything else about it, contact the person or organisation that gave you this link, and give them the reference you get when you send it."

  @es "Lo que escribas en este formulario se envía a la red «Acme», que lo recibe. Se usa para atender lo que envías con este formulario, y puede pasar a otros sistemas que usa la red, donde esta página no puede borrarlo. Esta página usa una cookie de sesión, necesaria para enviar el formulario, y guarda en clave tu dirección de red durante una hora como máximo, para limitar cuántos se envían. Para pedir que se borre lo que enviaste, o cualquier otra cosa sobre ello, dirígete a la persona u organización que te dio este enlace, y dale la referencia que recibes al enviarlo."

  test "FM69 the default text says where it goes, what is kept of who sends and how to have it deleted" do
    for {locale, said} <- [{"en", @en}, {"es", @es}] do
      Gettext.with_locale(TejenteWeb.Gettext, locale, fn ->
        assert OpenFormHTML.default_privacy("Acme") == said
      end)
    end
  end

  test "FM80 a count is forgotten when its window ends, not some time after" do
    key = {:open_form_privacy_test, System.unique_integer()}
    assert RateWindow.count(key, 100) == 1
    assert Map.has_key?(:sys.get_state(RateWindow), key)
    Process.sleep(200)
    refute Map.has_key?(:sys.get_state(RateWindow), key)

    # a window begun again is kept for its own time, not dropped by the end of the last one
    assert RateWindow.count(key, 1000) == 1
    Process.sleep(100)
    assert RateWindow.read(key) == 1
  end
end
