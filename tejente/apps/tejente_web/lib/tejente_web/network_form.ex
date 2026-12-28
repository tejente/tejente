defmodule TejenteWeb.NetworkForm do
  @moduledoc """
  The name and the address of a network about to be created, in the onboarding of the instance (ON12) and in open
  registration (OR8): the address follows the name until somebody writes in it, and what is refused is said by its
  field.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.Setup

  @max_name 100

  def blank, do: %{"name" => "", "address" => ""}

  @doc """
  ON41: the description of the area a network created on a screen is born with, in the language of the page.
  Read it in the process of the page: another does not have its language.
  """
  def first_area,
    do: gettext("General criteria of the network, until it has more specific areas.")

  @doc "The form after something was typed in it, and whether the address is already somebody's words."
  @spec typed(map(), boolean(), map(), [String.t()] | nil) :: {map(), boolean()}
  def typed(form, edited, typed, target) do
    form = Map.merge(form, Map.take(typed, ["name", "address"]))
    address? = target == ["network", "address"]

    # emptied, it follows again
    edited = if address?, do: form["address"] != "", else: edited

    if edited or address?,
      do: {form, edited},
      else: {%{form | "address" => Setup.slug(form["name"])}, edited}
  end

  @doc "What was sent: the form to show again, the id and the name."
  @spec sent(String.t(), String.t()) :: {map(), String.t(), String.t()}
  def sent(name, address) do
    trimmed = String.trim(name)

    id =
      case String.trim(address) do
        "" -> Setup.slug(trimmed)
        typed -> typed
      end

    {%{"name" => name, "address" => id}, id, trimmed}
  end

  @spec long_name?(String.t()) :: boolean()
  def long_name?(name), do: String.length(name) > @max_name

  @doc "What a use case refused, by field."
  @spec errors(term()) :: %{optional(:name | :address) => String.t()}
  def errors({:already_exists, _, _}),
    do: %{
      address:
        gettext(
          "That address is already taken. A deleted network keeps its address too. Choose another one."
        )
    }

  def errors({:invalid, _, :name}),
    do: %{name: gettext("Write a name of up to %{count} characters.", count: @max_name)}

  def errors({:invalid, _, :id}),
    do: %{
      address:
        gettext(
          "Write up to 63 lower case letters, numbers and hyphens, starting with a letter or a number."
        )
    }
end
