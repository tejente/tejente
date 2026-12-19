defmodule Tejente.Knowledge.Test.FixtureDocument do
  @moduledoc """
  The document IN18 is measured on: four sections of three linked statements each, so an import of
  it has four segments. `sections/0` is `[{title, [statement]}]`; `text/0` is the document.
  """
  @sections [
    {"Facades",
     [
       "Ventilated facades in zone B use 8 cm of mineral wool.",
       "The mineral wool is fixed with stainless steel anchors.",
       "The anchors are placed every 60 cm."
     ]},
    {"Roofs",
     [
       "Flat roofs use EPDM membranes.",
       "The EPDM membrane is laid over a 12 cm insulation board.",
       "The insulation board meets the transmittance limit of zone B."
     ]},
    {"Windows",
     [
       "Windows use triple glazing in zone B.",
       "Triple glazing keeps the transmittance under 0.8 W/m2K.",
       "Window frames are aluminium with a thermal break."
     ]},
    {"Partitions",
     [
       "Partitions between flats are 10 cm thick.",
       "The 10 cm partition meets the acoustic insulation of 50 dB.",
       "Acoustic tests are done on every second floor."
     ]}
  ]

  def sections, do: @sections

  def text,
    do:
      Enum.map_join(@sections, "\n\n", fn {title, ss} -> "# #{title}\n" <> Enum.join(ss, " ") end)
end
