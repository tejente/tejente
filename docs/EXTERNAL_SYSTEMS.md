# External systems: what your system receives

An administrator of a network registers the systems outside Tejente that may receive its cases, in
**Settings > External systems**. Tejente sends each one signed `POST` requests with a JSON body. This page says
how your system checks that a request is Tejente's and how to answer.

## Registering

1. The administrator gives a name, the address of your system and the areas it is allowed. Tejente shows the
   **signing secret** once: keep it in your system, it is not shown again.
2. Tejente sends a PIN to the e-mail of the administrator. With the right PIN it sends a test to your address.
3. Only an answer `200` confirms the system. With any other it stays pending and the test can be sent again.

The test carries no data of the network:

```text
{"type":"test","id":"msg_Zk3uQ1v9Xb7cT2mNpR5sLw8a","timestamp":"2027-01-15T10:30:00Z"}
```

## The address

- `https`, with a certificate valid for the name, and a name whose addresses are all public.
- No redirects are followed. You have 10 seconds to answer. Only the status is read: the body of your answer is
  ignored.
- An installation may allow `http` and private addresses (`TEJENTE_WEBHOOK_ALLOW_PRIVATE`, see
  [ENVIRONMENT.md](ENVIRONMENT.md)), for an automation in the same server or network.

## The signature

The format is [Standard Webhooks](https://www.standardwebhooks.com/), so its libraries verify it. Each request
has three headers:

| Header | What it holds |
|---|---|
| `webhook-id` | The id of the message, the same when it is sent again |
| `webhook-timestamp` | When it was sent, in seconds since 1970 |
| `webhook-signature` | `v1,` and the signature in base64 |

To check it:

1. Take the secret without its `whsec_` prefix and decode it from base64: those bytes are the key.
2. Join the value of `webhook-id`, a dot, the value of `webhook-timestamp`, a dot and the body **exactly as it
   arrived**, before parsing it.
3. Compute the HMAC-SHA256 of that text with the key and encode it in base64.
4. Compare it, in constant time, with what follows `v1,` in `webhook-signature`.
5. Refuse a message whose timestamp is more than a few minutes from your clock, so nobody can send an old one
   again.

## Example

This secret is only an example.

```text
secret: whsec_dGVqZW50ZS1leGFtcGxlLXNpZ25pbmctc2VjcmV0ISE=
webhook-id: msg_Zk3uQ1v9Xb7cT2mNpR5sLw8a
webhook-timestamp: 1800009000
webhook-signature: v1,pO/OGZZVLNMpb+nRIjNAali0aAUxg5ER6KdlwLUci2o=
```

The body, with no line break at the end:

```json
{"type":"test","id":"msg_Zk3uQ1v9Xb7cT2mNpR5sLw8a","timestamp":"2027-01-15T10:30:00Z"}
```

With a shell:

```bash
key=$(printf '%s' 'dGVqZW50ZS1leGFtcGxlLXNpZ25pbmctc2VjcmV0ISE=' | base64 -d | od -An -tx1 | tr -d ' \n')
printf '%s' 'msg_Zk3uQ1v9Xb7cT2mNpR5sLw8a.1800009000.{"type":"test","id":"msg_Zk3uQ1v9Xb7cT2mNpR5sLw8a","timestamp":"2027-01-15T10:30:00Z"}' \
  | openssl dgst -sha256 -mac HMAC -macopt "hexkey:$key" -binary | base64
```

It prints the signature above, without the `v1,`.
