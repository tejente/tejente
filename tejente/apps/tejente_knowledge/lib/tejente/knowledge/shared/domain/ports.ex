defmodule Tejente.Knowledge.Shared.Domain.Ports do
  @moduledoc """
  Ports of the Knowledge context, translated from `packages/core/src/ports.ts`.

  Conventions (see `docs/MIGRATION-NOTES.md`):
  - The first argument of every store callback is a `Tejente.Knowledge.Shared.Domain.Scope`
    (reads outside a transaction) or a `Tejente.Knowledge.Shared.Domain.Tx` (inside the
    unit of work, which locks the rows read). Writes require a `Tx`. So no store
    call can run without a network (ADR-031).
  - Errors are data: `{:error, reason}`, never exceptions.
  - Store ports live in the domain of their module (`Tejente.Knowledge.Claims.Domain.ClaimStore`,
    `GapStore`, `DisputeStore`, `SubscriptionStore`, `DependencyGraph`,
    `ImportJobStore`); cross-cutting ones under this namespace.
  - Ports whose test doubles keep per-test state (`Clock`, `IdGenerator`, `Embedder`,
    `SourceFetcher`, `VectorIndex.models/1`) also take the scope first: the scope's
    opaque `handle` selects the adapter instance (nil in production).
  """
end
