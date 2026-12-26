defmodule Tejente.Accounts.Integration.LegalPublicationRepositoryTest do
  @moduledoc "LT2, LT5 on the real table."
  use Tejente.Accounts.Test.DataCase, async: false

  use Tejente.Accounts.Test.LegalPublicationContract,
    repository: Tejente.Accounts.LegalTexts.Infrastructure.Persistence.EctoPublicationRepository
end
