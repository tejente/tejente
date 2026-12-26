defmodule Tejente.Knowledge.S3SignatureTest do
  # AD7: the S3 requests are signed with AWS Signature Version 4. The expected values are the ones AWS
  # publishes for its S3 header-based authentication examples (keys, date and bucket are theirs).
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Shared.Infrastructure.S3.Signature

  @credentials %{
    access_key: "AKIAIOSFODNN7EXAMPLE",
    secret_key: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
    region: "us-east-1"
  }
  @at ~U[2013-05-24 00:00:00Z]
  @host {"host", "examplebucket.s3.amazonaws.com"}
  @empty "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

  defp signature(method, path, query, headers, hash) do
    headers =
      [@host, {"x-amz-content-sha256", hash}, {"x-amz-date", "20130524T000000Z"}] ++ headers

    "AWS4-HMAC-SHA256 " <> value =
      Signature.authorization(@credentials, method, path, query, headers, hash, @at)

    assert value =~ "Credential=AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request"
    refute value =~ @credentials.secret_key
    value |> String.split("Signature=") |> List.last()
  end

  test "AD7 signs a ranged GET of an object" do
    assert signature("GET", "/test.txt", [], [{"range", "bytes=0-9"}], @empty) ==
             "f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41"
  end

  test "AD7 signs a PUT, encoding the path and hashing the body" do
    body = "Welcome to Amazon S3."
    hash = Signature.hash(body)

    assert signature(
             "PUT",
             "/test$file.text",
             [],
             [
               {"date", "Fri, 24 May 2013 00:00:00 GMT"},
               {"x-amz-storage-class", "REDUCED_REDUNDANCY"}
             ],
             hash
           ) == "98ad721746da40c64f1a55b78f14c238d841ea1380cd77a1b5971af0ece108bd"
  end

  test "AD7 signs a query without a value and a query with several, in order" do
    assert signature("GET", "/", [{"lifecycle", ""}], [], @empty) ==
             "fea454ca298b7da1c68078a5d1bdbfbbe0d65c699e0f91ac7a200a0136783543"

    assert signature("GET", "/", [{"prefix", "J"}, {"max-keys", "2"}], [], @empty) ==
             "34b48302e7b5fa45bde8084f4b7868a86f0a534bc59db6670ed5711ef69dc6f7"
  end
end
