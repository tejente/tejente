# External systems: what your system receives

An administrator of a network registers the systems outside Tejente that may receive its cases, in
**Settings > External systems**. Tejente sends each one signed `POST` requests with a JSON body. This page says
how your system checks that a request is Tejente's and how to answer.

## What is sent

- A **test**, when the address is confirmed and when an administrator asks for one. It carries no data.
- A **notice**, when something happens in a case whose workflow names your system (see [Notices](#notices)).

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

## Notices

A workflow says which systems it tells and of which events (`notifies`, in `workflow create` and `update`;
`workflow systems` lists the systems of an area by id and name). The events are those of a case and of its
works: `case.started`, `case.advanced`, `case.finished`, `case.stalled`, `case.blocked`, `case.resumed`,
`case.cancelled`, `work.created`, `work.assigned`, `work.state_changed`, `work.closed` and `work.overdue`, each
of every phase or of those named. An open case follows the version it started with until `case-upgrade`.
An `update` that does not send `notifies` keeps it; if a system in it is not available for the area any more,
the update is refused naming it, and `notifies` has to be sent again without it. What waits for approval
(`pending`, and Today in the web) says which systems a version would tell and stop telling.

A notice has the three headers and the signature above. Answer any `2xx` within 10 seconds. With anything else
it is sent again, with the same `webhook-id` and growing waits (1, 2, 5, 15 and 30 minutes, then 1, 2 and 4
hours), during 48 hours; after that it is dropped. When your system answers again, what failed because it
was down (no connection, a timeout, `5xx`, `429` or `408`) is sent sooner; what you answered with another
status keeps its own waits, and does not hold back the notices that follow. A notice may arrive twice, so keep the `webhook-id` you have
dealt with. Order is not promised: `event.time` says when it happened and `sequence` grows within a case. It
has gaps: a notice that was dropped, or an event your system is not told of, leaves a number you never get,
so do not wait for it. While Tejente is being upgraded, an event handled by a server still on the previous
release queues no notice.
So while your system is switched off, answer `503` and not `404`.

The case is the one there is **when the notice is sent**, not when the event happened.

| Field | What it holds |
|---|---|
| `version` | The version of this format: `1`. Fields may be added without changing it |
| `type` | `notice` |
| `id` | The same value as `webhook-id` |
| `sequence` | A number that grows within the case |
| `event` | `name`, `time`, `by`, and `phase` and `reason` when it has them |
| `network` | `id` and `name` |
| `case` | `id`, `name`, `state`, `phase`, `link`, `workflow`, `history`, `phases`, `entities`, `claims`, `pointers`, `gaps`, `works` and `documents`; `reason` and `stalled` when it has them |
| `truncated` | `true` when something was cut: a notice above 1 MB loses the oldest history and notes and the longest texts, and a work carries its latest 200 notes |

- `phases` are those the case reached, each with its `work`: title, description, acceptance, state, assignees by
  name, result and notes. `works` are the other works hanging from the case, in the same shape.
- `entities` are those hanging from the case or from its works, such as the client, with your own reference in
  `external_id` when the network has it.
- `documents` are their id and title, never the file.
- `claims` are those a search of the network answers with: `active`, `suspect`, `disputed` and `expired`,
  each with `valid_until` when it has one and `notice` when it is not plainly active, which you should show
  with its text. Gaps go while `open`, `proposed` or `resolved`, and pointers and documents while active.
  Works go in every state, with their `state`.
- Members are written by name. In `history`, the `to` of a `blocked` entry is a member's name, the name of a
  phase or a role; a `reason` may still hold the id of somebody who is not a member any more.
- A field with no value is left out.

What a notice carries is what the **areas your system is allowed** hold. Nothing of another area goes, nor a
claim its area does not read, nor a document ever shared with certain people, nor a secret, and e-mail
addresses written in a text are replaced by `[e-mail removed]`, also when the at sign is encoded or
invisible characters are mixed in. What is stuck to an address with no space or separator, such as the rest of
a link, goes with it. A name of one word after the at sign (`react@18`, `pkg@latest`, `ana@intranet`) is left,
except `localhost`. What is
left out is not counted nor mentioned. What was sent cannot be called back: when an administrator takes an
area away or disables your system, only what is waiting stops.

### Example

<!-- notice-example -->
```json
{
  "version": 1,
  "type": "notice",
  "id": "msg_22",
  "sequence": 2,
  "event": {
    "name": "case.advanced",
    "time": "2026-12-10T10:00:00Z",
    "by": "Pedro Gil",
    "phase": "planificacion"
  },
  "network": {
    "id": "acme",
    "name": "Acme Studio"
  },
  "case": {
    "id": "case_7",
    "name": "Acme extension",
    "phase": "planificacion",
    "state": "open",
    "link": "https://tejente.example.com/n/acme/cases/case_7",
    "workflow": {
      "version": 1,
      "name": "Delivery"
    },
    "history": [
      {
        "version": 1,
        "by": "Marta Ruiz",
        "at": "2026-12-10T10:00:00Z",
        "kind": "started"
      },
      {
        "by": "Marta Ruiz",
        "phase": "analisis",
        "at": "2026-12-10T10:00:00Z",
        "kind": "phase",
        "work_id": "work_8"
      },
      {
        "by": "Pedro Gil",
        "phase": "planificacion",
        "at": "2026-12-10T10:00:00Z",
        "kind": "phase",
        "work_id": "work_18"
      },
      {
        "id": "claim_fee",
        "type": "claim",
        "by": "Marta Ruiz",
        "at": "2026-12-10T10:00:00Z",
        "kind": "attached"
      },
      {
        "id": "gap_permit",
        "type": "gap",
        "by": "Marta Ruiz",
        "at": "2026-12-10T10:00:00Z",
        "kind": "attached"
      },
      {
        "id": "pointer_plans",
        "type": "pointer",
        "by": "Marta Ruiz",
        "at": "2026-12-10T10:00:00Z",
        "kind": "attached"
      },
      {
        "id": "doc_offer",
        "type": "document",
        "by": "Marta Ruiz",
        "at": "2026-12-10T10:00:00Z",
        "kind": "attached"
      },
      {
        "id": "work_survey",
        "type": "work",
        "by": "Marta Ruiz",
        "at": "2026-12-10T10:00:00Z",
        "kind": "attached"
      }
    ],
    "phases": [
      {
        "phase": "analisis",
        "visit": 1,
        "opened_at": "2026-12-10T10:00:00Z",
        "closed_at": "2026-12-10T10:00:00Z",
        "closed_by": "Pedro Gil",
        "outcome": "done",
        "work": {
          "id": "work_8",
          "state": "done",
          "title": "Analyse Acme extension",
          "description": "What analisis asks of Acme extension.",
          "acceptance": "Done when analisis is.",
          "assignees": [
            "Pedro Gil"
          ],
          "result": {
            "reason": "Scope agreed.",
            "outcome": "done"
          },
          "notes": [
            {
              "by": "Pedro Gil",
              "at": "2026-12-10T10:00:00Z",
              "text": "The client wants it before summer."
            }
          ]
        }
      },
      {
        "phase": "planificacion",
        "visit": 1,
        "opened_at": "2026-12-10T10:00:00Z",
        "work": {
          "id": "work_18",
          "state": "open",
          "title": "Plan Acme extension",
          "description": "What planificacion asks of Acme extension.",
          "acceptance": "Done when planificacion is.",
          "assignees": [
            "Pedro Gil"
          ],
          "notes": []
        }
      }
    ],
    "entities": [
      {
        "id": "ent_client",
        "type": "client",
        "name": "Acme S.L.",
        "aliases": [
          "Acme"
        ],
        "external_id": "CLI-0042"
      }
    ],
    "claims": [
      {
        "id": "claim_fee",
        "type": "fact",
        "state": "active",
        "text": "The fee of an extension is 8 percent."
      }
    ],
    "pointers": [
      {
        "id": "pointer_plans",
        "name": "Plans of the house",
        "state": "active",
        "description": "Where Plans of the house lives."
      }
    ],
    "gaps": [
      {
        "id": "gap_permit",
        "state": "open",
        "question": "Which permit does the extension need?"
      }
    ],
    "works": [
      {
        "id": "work_survey",
        "state": "open",
        "title": "Survey the house",
        "description": "Measure every room.",
        "assignees": [],
        "notes": []
      }
    ],
    "documents": [
      {
        "id": "doc_offer",
        "title": "Signed offer"
      }
    ]
  },
  "truncated": false
}
```
