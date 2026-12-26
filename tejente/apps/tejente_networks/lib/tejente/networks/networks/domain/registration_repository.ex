defmodule Tejente.Networks.Networks.Domain.RegistrationRepository do
  @moduledoc "Port of the registration of the instance: one, with its defaults until it is saved."
  alias Tejente.Networks.Networks.Domain.Registration

  @callback get() :: Registration.t()
  @callback save(Registration.t()) :: :ok
end
