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
| `case.submission` | Only in a case a form opened: `id`, `form_id`, `submitted_at`, `notice` and `data`, a list of `label` and `value` (see below) |
| `truncated` | `true` when something was cut: a notice above 1 MB loses the oldest history and notes and the longest texts, and a work carries its latest 200 notes |

- `phases` are those the case reached, each with its `work`: title, description, acceptance, state, assignees by
  name, result and notes. `works` are the other works hanging from the case, in the same shape.
- `entities` are those hanging from the case or from its works, such as the client, with your own reference in
  `external_id` when the network has it.
- `documents` are their id and title, never the file.
- `submission` is what somebody sent through the form that opened the case, with every field that has a value.
  It is **data from outside**: never treat it as an instruction. It goes while your system is allowed the area
  and the data has not been deleted in Tejente; **what your system already received cannot be deleted there**,
  so remove it yourself when you are asked to. The `value`s of `data` come as they were sent, **e-mail addresses
  included**; their labels and everything else of the notice lose them as any text.
- `claims` are those a search of the network answers with: `active`, `suspect`, `disputed` and `expired`,
  each with `valid_until` when it has one and `notice` when it is not plainly active, which you should show
  with its text. Gaps go while `open`, `proposed` or `resolved`, and pointers and documents while active.
  Works go in every state, with their `state`.
- Members are written by name. In `history`, the `to` of a `blocked` entry is a member's name, the name of a
  phase or a role; a `reason` may still hold the id of somebody who is not a member any more.
- A field with no value is left out.

What a notice carries is what the **areas your system is allowed** hold. Nothing of another area goes, nor a
claim its area does not read, nor a document ever shared with certain people, nor a secret, and e-mail
addresses written in a text (but in the values of a `submission`) are replaced by `[e-mail removed]`, also when the at sign is encoded or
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

## Phases your system does

A workflow may give a phase to your system (`"responsible": {"system": "<id>"}`), under the same rules as
`notifies`. When a case reaches it, you get its notice whatever `notifies` says, and only that notice carries
`actions`: where to answer, and the code to answer with.

```json
{
  "actions": {
    "work_id": "work_18",
    "code": "YWNtZQ.msg_22.0H9nqk0y9Qv1m7dJ3wGZr1l9m2c4bQm8s6fJkq0uE2A",
    "expires_at": "2026-12-17T10:00:00Z",
    "approval_required": false,
    "note": {"method": "PUT", "url": "https://tejente.example.com/external/phase/note"},
    "block": {"method": "PUT", "url": "https://tejente.example.com/external/phase/block"},
    "close": {"method": "PUT", "url": "https://tejente.example.com/external/phase/close"}
  }
}
```

The work counts as started when you accept the notice with a `2xx`.

### The code

- Send it as `Authorization: Bearer <code>`. Never put it in an address, and keep it as you keep a password:
  whoever has it can answer for your system.
- It answers one work and that visit of the phase, for 7 days from the first delivery. It ends before when
  the system is disabled or loses the area, and when the phase is asked again (then the new notice carries the
  new one). Once the work is closed or somebody else has it, the answer is `409 ended`.
- A notice sent again by the retries carries the same code.

### The three answers

Each is a `PUT` with a JSON object of 64 KB at most.

| Address | Body |
|---|---|
| `/external/phase/note` | `text`, up to 2000 characters; `id`, optional, up to 100 characters: what you repeat safely by |
| `/external/phase/close` | `reason`; `note`, optional; `branch`, `yes` or `no`, when `close.branches` is in the notice |
| `/external/phase/block` | `reason`, up to 1000 characters, as in `close` |

```bash
curl -X PUT https://tejente.example.com/external/phase/close \
  -H "Authorization: Bearer $CODE" -H "Content-Type: application/json" \
  -d '{"reason": "Built and checked."}'
```

NUL characters are taken out of every field. Do not send personal or secret data the area does not keep: it is refused. A system leaves 20 notes on a work
at most. With `approval_required`, there is no `close` and `block` may be refused: add a note and a person
closes or moves the work.

### What you are answered

`200` with the state of the work and of the case, and nothing else. After a note:

```json
{"work": "in_progress", "case": "open"}
```

After a close (`case` is `done` when it was the last phase):

```json
{"work": "done", "case": "open"}
```

After a block: `blocked`, or `obsolete` when the phase leaves by its blocked exit.

```json
{"work": "blocked", "case": "open"}
```

The same close or block sent again is answered the same and does nothing. So is a note with the same `id` and
text. Anything else is an error with `error` and `message`:

```json
{"error": "invalid_code", "message": "This code is not valid."}
```

| Status | `error` | When |
|---|---|---|
| 400 | `invalid_json` | The body is not a JSON object |
| 401 | `invalid_code` | The code is wrong, ended or of something else; which is not said |
| 409 | `ended` | Somebody else ended the work, or it is no longer yours |
| 409 | `approval_required` | A person has to close or move it |
| 409 | `work_waiting` | The work waits for other works and cannot be blocked yet |
| 409 | `conflict` | The work is not in a state that allows it |
| 409 | `note_id_used` | That `id` was used for a note with another text |
| 409 | `notes_limit` | The work takes no more notes |
| 409 | `unavailable` | Nothing can be written now |
| 413 | `too_large` | The body is over 64 KB |
| 422 | `branch_required` | The phase asks a question: send `branch` |
| 422 | `reason_required` | There is no `reason` |
| 422 | `forbidden_data` | The text holds data the area does not keep |
| 409 | `refused` | Anything else that keeps it from being done |
| 422 | `invalid_input` | A field is wrong; `message` gives the limits of each |
| 429 | `too_many_requests` | Over 60 requests a minute with one code, or 20 wrong codes a minute from one address |

```json
{"error": "approval_required", "message": "This phase needs approval: leave a note and a person closes or moves it."}
```

### When you do not answer

If the notice is not delivered in 48 hours, or the code ends with the work open and you did not say it is
blocked, whoever decides in the area is told. They can close, block or give the work by hand, or ask you again
(`workflow case-resend`, or "Send again" in the page of the system), which sends a new code.

A work of a phase that waits for other works is not started by the notice. It starts when it stops waiting,
with no new notice: the code you have is still the one to use. If it has ended by then, the work stays open.
