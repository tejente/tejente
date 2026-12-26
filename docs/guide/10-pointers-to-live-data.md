# 10. Pointers to live data

![A small black creature stops a net with one hand and points with a very long arm to a fish in its bowl](../assets/tejente-illustrations/07-pointers-not-copies.png)

Some answers change every hour: the stock of a lamp, the state of an order, today's price. Writing them down
would make them wrong. For those, Tejente keeps a **pointer**: where the data lives and how to read it.

## Claim or pointer?

Ask yourself: **would I have to correct it every week?**

| Question | What you need |
|---|---|
| How long do customers have to return a product? | A claim |
| Has order 1042 been delivered? | A pointer to the orders system |
| Who approves refunds over 500 euros? | A claim |
| How many lamps are left? | A pointer to the stock system |

Often you want both: the claim gives the rule and the pointer gives the figure.

## What it looks like

> **You:** Can order 1042 still be returned?
>
> **Agent:** The rule is 30 days from delivery. Tejente says delivery dates are in the orders system, so I looked
> there: it arrived 12 days ago. Yes, it can.

Tejente gave the rule and the place. The agent opened the orders system **with your access**. If you cannot open
that system, your agent cannot either.

## What a good pointer says

- **What you will find there**, in the words people use to ask for it.
- **Where it is and how to read it**: the system and the steps, or the person to ask.
- **When to use it.** "For the delivery date, not for the invoice date" prevents a wrong answer.

It never holds a password, and it never holds the value.

A pointer can lead to a person or a document too, not only to a system. Like a claim, a new one waits for the
owner of the area to approve it.

## Get more out of it

- **Start with the three systems you open most.** That covers most questions about live data.
- **Link the pointer to the claims it helps.** Whoever finds the rule then also finds where the figure is.
- **Say when it is broken.** If a pointer leads nowhere, ask your agent to report it. If it works, ask it to
  confirm that: it is how others know it can be trusted.

## Common mistakes

- **Saving the figure "just for today".** Tomorrow somebody will read it as current.
- **Pointing to the front door.** "It is in the ERP" does not help. Say which screen or which query.
- **Leaving out who can open it.** If access has to be requested, say from whom.

---

[Previous: Expiry, disputes and suspicion](09-expiry-disputes-and-suspicion.md) · [Guide contents](README.md) ·
[Next: Permissions and privacy](11-permissions-and-privacy.md)
