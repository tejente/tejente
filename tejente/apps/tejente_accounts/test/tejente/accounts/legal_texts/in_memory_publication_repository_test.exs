defmodule Tejente.Accounts.LegalTexts.InMemoryPublicationRepositoryTest do
  use ExUnit.Case, async: true

  use Tejente.Accounts.Test.LegalPublicationContract,
    repository: Tejente.Accounts.Test.InMemoryPublicationRepository
end
