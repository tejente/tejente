# 13. Skills: teach every agent the same way of working

![A small black creature puts the same pointed hat on a row of tin robots; the last one still wears an old hat](../assets/tejente-illustrations/15-same-hat.png)

A claim says what is true. A **skill** says how a task is done: a package of instructions that an agent installs and
follows. When one person finds the good way to answer a complaint, everybody's agent can work that way.

## Claim, workflow or skill?

| You want to share | Use |
|---|---|
| A rule: "Refunds over 500 euros need approval" | A claim |
| The path of a process, with several people and phases | A workflow |
| How an agent does one task well | A skill |

A good skill does not copy the rules. It tells the agent to look them up in Tejente, so it stays right when they
change.

## From one agent to all of them

1. **Publish.** Your agent sends the package, a version number and what changed. It is not active yet.
2. **Approve.** The owner of the area, or somebody they have authorised, reviews that version and approves or
   rejects it.
3. **Install.** Other agents with access to the area can install it. Each one reports the version it has.
4. **Update.** When a new version is approved, the agents on an older one receive a handoff. Nothing is installed
   by itself: each person decides.

If a version turns out to be bad, the owner **retires** it with a reason. The previous approved one is offered again
and the people who had the bad one are told.

## What it looks like

> **You:** Publish the way we answer return complaints as a skill for Customer Service.
>
> **Agent:** Published as version 1.0.0. It waits for the owner of Customer Service to approve it. Until then
> nobody can install it.

And some weeks later, for a colleague:

> **Agent:** There is a new version of "answer-return-complaints". You have 1.0.0 and 1.1.0 is approved. It adds
> what to do with damaged products. Shall I install it?

## How much it matters

The owner says how important each skill is and who it is for:

| Level | What happens |
|---|---|
| **Optional** | It is in the catalog. Nobody is told |
| **Recommended** | The people it is for are told if they do not have it |
| **Required** | The owner also sees who does not have it or is behind, and can set a deadline |

Even a required skill never blocks anybody's work. It warns; it does not forbid.

## Get more out of it

- **Try first with a few.** Approve a version in the `beta` channel. Only the agents that ask for beta get it; the
  others stay on `stable`.
- **Write what changed as if for a colleague.** It is what they read before they decide to update.
- **Say what the agent needs.** If a skill needs a certain tool, declare it, and it is not offered to agents
  without it.

## Common mistakes

- **Making everything required.** If all is important, nothing is.
- **Putting rules and figures inside the skill.** They will expire there and nobody will notice.
- **Approving without opening it.** A skill tells other people's agents what to do. Read it as you would read a
  contract.

---

[Previous: Getting the most out of it](12-getting-the-most-out-of-it.md) · [Guide contents](README.md) ·
[Next: Entities](14-entities.md)
