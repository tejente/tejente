defmodule TejenteWeb.AccountFields do
  @moduledoc """
  What is asked of whoever creates the account that will administer a network, by the onboarding of the instance
  (ON15) or by open registration (OR7): each function answers what is wrong, or nil.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias Tejente.Accounts.Users.Application.RegisterUser
  alias Tejente.Networks.Memberships.Application.UpdateMember
  alias TejenteWeb.Setup

  # when nothing of the name can be part of an id
  @fallback_id "admin"

  @spec name_error(String.t()) :: String.t() | nil
  def name_error(name) do
    case UpdateMember.check_name(name) do
      :ok -> nil
      {:error, _} -> gettext("Write a name of up to 60 characters, without “@”.")
    end
  end

  # the e-mail is judged apart: a valid one here keeps the answer about the password alone
  @spec password_error(term()) :: String.t() | nil
  def password_error(password) do
    case RegisterUser.check(%{email: "any@example.com", password: password}) do
      :ok ->
        nil

      {:error, _} ->
        gettext(
          "The password needs between 12 and 72 characters; accented letters and emoji count as more than one."
        )
    end
  end

  @doc "AUTH17, LT13: the box ticked, and on the texts still in force (`TejenteWeb.LegalAcceptance.check/1`)."
  @spec terms_error(term(), {:ok, map()} | :changed) :: String.t() | nil
  def terms_error("true", {:ok, _}), do: nil

  def terms_error("true", :changed),
    do:
      gettext(
        "The terms of use and the privacy policy changed while you were filling this in. Read them again and accept them."
      )

  def terms_error(_, _),
    do: gettext("Accept the terms of use and the privacy policy to create the account.")

  @doc "The actor id a name gives, never one the log keeps for who is not a member (AUTH22)."
  @spec actor_id(String.t()) :: String.t()
  def actor_id(name) do
    slug = Setup.slug(name)

    cond do
      slug == "" -> @fallback_id
      Setup.reserved_id?(slug) -> slug <> "-2"
      true -> slug
    end
  end
end
