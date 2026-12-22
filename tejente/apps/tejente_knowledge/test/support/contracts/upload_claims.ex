defmodule Tejente.Knowledge.Test.Contracts.UploadClaimsContract do
  @moduledoc false

  # A claim of zero seconds has ended already, so no test waits: the database keeps its own time.
  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "UploadClaims" do
        test "CU31 one holds the claim of an upload until it gives it up or it ends" do
          a = adapters()
          s = a.d.scope
          upload = "upload-0123456789abcdef"

          assert a.d.upload_claims.acquire(s, upload, "a", 60)
          refute a.d.upload_claims.acquire(s, upload, "b", 60)

          assert a.d.upload_claims.renew(s, upload, "a", 60)
          refute a.d.upload_claims.renew(s, upload, "b", 60)
          :ok = a.d.upload_claims.release(s, upload, "b")
          refute a.d.upload_claims.acquire(s, upload, "b", 60)

          :ok = a.d.upload_claims.release(s, upload, "a")
          assert a.d.upload_claims.acquire(s, upload, "b", 0)
          assert a.d.upload_claims.acquire(s, upload, "c", 60)
          refute a.d.upload_claims.renew(s, upload, "b", 60)
        end
      end
    end
  end
end
