defmodule TejenteWeb.SecretsCryptoTest do
  # OS13: the JavaScript the browser runs (`assets/js/secret_crypto.js`, the same file both screens import)
  # exercised with node's WebCrypto, and checked against `:crypto` in both directions.
  use ExUnit.Case, async: true

  @source Path.expand("../../assets/js/secret_crypto.js", __DIR__)
  @node System.find_executable("node")
  if is_nil(@node), do: @moduletag(skip: "node is not installed")

  @script """
  import * as s from "./secret_crypto.mjs"

  const out = {}
  const fails = async input => s.decryptSecret(input).then(() => false, () => true)
  const flip = text => {
    const bytes = s.fromBase64Url(text)
    bytes[0] ^= 1
    return s.toBase64Url(bytes)
  }

  const text = "pässword ✓ \\n second line"
  const a = await s.encryptSecret(text, "estudio")
  const b = await s.encryptSecret(text, "estudio")
  const good = {...a, network: "estudio"}

  out.roundtrip = (await s.decryptSecret(good)) === text
  out.fresh = a.key !== b.key && a.iv !== b.iv && a.ciphertext !== b.ciphertext
  out.sizes = [s.fromBase64Url(a.key).length, s.fromBase64Url(a.iv).length]
  out.wrongKey = await fails({...good, key: b.key})
  out.alteredText = await fails({...good, ciphertext: flip(a.ciphertext)})
  out.alteredIv = await fails({...good, iv: flip(a.iv)})
  out.otherNetwork = await fails({...good, network: "globex"})

  const token = "t".repeat(43)
  const link = s.buildLink("https://host", "estudio", token, a.key)
  const url = new URL(link)
  out.afterHash = url.pathname === "/s" && url.search === "" && url.hash.includes(a.key)
  const parsed = s.parseFragment(url.hash)
  out.parsed = parsed.network === "estudio" && parsed.token === token && parsed.key === a.key
  out.notLinks = ["", "#", "#estudio.x.y", `#estudio.${token}`].map(s.parseFragment)

  const [key, iv, ciphertext] = process.argv.slice(2)
  out.fromElixir = await s.decryptSecret({key, iv, ciphertext, network: "estudio"})
  out.forElixir = a
  console.log(JSON.stringify(out))
  """

  @tag :tmp_dir
  test "OS13 what the browser code encrypts it decrypts, and a wrong key or altered text fails",
       %{tmp_dir: dir} do
    File.cp!(@source, Path.join(dir, "secret_crypto.mjs"))
    File.write!(Path.join(dir, "check.mjs"), @script)

    aad = "tejente-secret|v1|estudio"
    key = :crypto.strong_rand_bytes(32)
    iv = :crypto.strong_rand_bytes(12)

    {data, tag} =
      :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, "from elixir", aad, 16, true)

    args = Enum.map([key, iv, data <> tag], &Base.url_encode64(&1, padding: false))
    {output, 0} = System.cmd(@node, ["check.mjs" | args], cd: dir)
    out = Jason.decode!(output)

    for check <- ~w(roundtrip fresh wrongKey alteredText alteredIv otherNetwork afterHash parsed) do
      assert out[check] == true, check
    end

    assert out["sizes"] == [32, 12]
    assert out["notLinks"] == [nil, nil, nil, nil]
    assert out["fromElixir"] == "from elixir"

    sealed = out["forElixir"]

    [key, iv, ciphertext] =
      Enum.map(~w(key iv ciphertext), &Base.url_decode64!(sealed[&1], padding: false))

    {data, tag} = :erlang.split_binary(ciphertext, byte_size(ciphertext) - 16)

    assert :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, data, aad, tag, false) ==
             "pässword ✓ \n second line"
  end
end
