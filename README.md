<div align="center">

<img src="docs/icons/tejente-banner.png" alt="Tejente" width="520">

**A governed company brain for your people's AI agents.**

*Tejente is the map and the criterion. Your agents are the hands.*

![Status: beta](https://img.shields.io/badge/status-beta-17999a)
![License: BSL 1.1](https://img.shields.io/badge/license-BSL%201.1-17999a)
![Interface: MCP](https://img.shields.io/badge/interface-MCP-17999a)
![Elixir + Phoenix](https://img.shields.io/badge/Elixir-Phoenix-4B275F?logo=elixir&logoColor=white)
![PostgreSQL 17](https://img.shields.io/badge/PostgreSQL%2017-pgvector-4169E1?logo=postgresql&logoColor=white)

[Why](#why) · [AI-first](#ai-first-agent-first) · [Not a RAG](#not-a-rag) · [What it does](#what-it-does) · [Install](#install) · [Connect your agent](#connect-your-agent) · [Documentation](#documentation) · [Principles](#principles) · [License](#license)

</div>

---

## Why

Every company already knows how it works, but that knowledge is scattered
across people, emails and documents. AI agents work fast and know none of
it: they invent, or someone has to explain everything again every time.

Tejente is where a company keeps what it knows, governed: every fact has an
owner, a validity and permissions. Each employee's agents check Tejente
before answering, and when something is missing or expired **they say so
instead of inventing**.

## AI-first, agent-first

Tejente is not another dashboard. It is a server built for AI agents,
spoken to through MCP. Your people's agents are the interface: they search
the company brain, propose what they learn, pick up work, hand it over and
close it, all with their person's identity and permissions.

Day-to-day use and the governance of a network (areas, members, roles, workflows)
happen through MCP, from whatever agent each person already uses. The web is there
to look, to decide and to set up the server: mail, AI keys, registration. If your company works through agents, Tejente is the layer
that keeps them aligned: one map, one criterion, many hands.

## Not a RAG

Tejente is not a RAG and not a place to upload everything. Dumping documents
in and searching over the pile is exactly what it refuses to be. What enters
Tejente is governed: proposed, owned, approved, and given an expiry. If it
is not worth an assistant knowing in three months, it does not belong here.

That discipline is the product. A company brain is not the sum of its
documents; it is what the company affirms, who answers for it, and until
when.

## What it does

| | |
|---|---|
| 📚 **Governed knowledge** | Claims with owner, state, expiry, disputes and full traceability. Search returns what the company affirms today. |
| 📥 **Pending** | One tray per agent: decisions, handoffs, gaps and works waiting for you, nothing blocking in silence. |
| 🤝 **Works and handoffs** | Work passes from person to agent and back, with acknowledgement and closure in the same session. |
| 🧭 **Pointers and entities** | Tejente never connects to your systems or holds their credentials. It tells each agent where to look; agents connect with their person's identity. |
| 🔁 **Workflows** | One template per area; each phase creates its work and closing it weaves the next one automatically. Every case is a living file. |
| 🧩 **Skills library** | The network teaches agents how to work in it, installed per agent with their person's permission. |
| 📄 **Documents with citations** | Ingest a PDF and each claim it gives cites its page. Originals are kept encrypted, on disk or in your S3 bucket. |
| 🔔 **Notices** | Follow a claim, an area or a question, and get an e-mail when a case starts, is blocked or finishes. |
| 🔑 **One-time secrets** | Pass on a password that is read once and then deleted. Agents can ask for one, never read it. |
| 🛠️ **Easy to run** | With the install script, each of these is one command: install, back up, restore, update and roll back. |
| 🔌 **MCP first** | Your agents do through MCP what your people let them do, and nothing else. |

## Self-hosted, your data at home

Tejente installs on your own server, and what it stores is stored there: governance-first,
built in Europe, GDPR-friendly by design.

> [!NOTE]
> **What leaves the server.** The text that the AI models read (searches, claims, imported documents) goes to
> [OpenRouter](https://openrouter.ai), only to providers that do not keep it unless you change that. If you set up
> mail, a webhook or an S3 bucket, what they carry goes there too.

## Install

**On a server.** A clean Linux server with 2 GB of memory, a domain that points to it, ports 80 and 443 open and an
[OpenRouter API key](https://openrouter.ai/keys):

```bash
curl -fsSL https://github.com/tejente/tejente/releases/latest/download/install.sh | sudo sh
```

It asks before each change, and sets up HTTPS and the database. If the server already runs a proxy, Coolify or
Easypanel, or you would rather read each file first, the [installation guide](docs/INSTALL.md) has the other ways.

**Several instances,** for your clients or your own company: [`tejente-fleet`](tejente/docs/FLEET.md) creates the
servers and installs them, from Linux or WSL.

**On your computer,** to try it: you need Docker and the same API key. Copy one Compose file and start it, as the
[quick start](docs/INSTALL.md#quick-start-on-your-computer) explains.

**From the source code,** to develop: you need Elixir, Docker and an OpenRouter API key.

```bash
cd tejente
```

```bash
make init
```

Set `OPENROUTER_API_KEY` and the first administrator in `.env`, then:

```bash
make up
```

The web is at `http://localhost:4000`. Operation and backups: [`tejente/README.md`](tejente/README.md).

## Connect your agent

In your network, open **Connect** and choose your assistant: the screen gives the steps for each one.

- **Claude and ChatGPT** connect with your e-mail and a code. The server needs a public address, mail and
  [one more setting](docs/ENVIRONMENT.md#claude-and-chatgpt), which the install script sets for you.
- **Any other agent that speaks MCP** connects with an API key, which can be limited to reading.

Then ask it: *"Who are you in Tejente, and what can you do?"* In a new network it offers to lead you to a first
useful answer; you can also ask it *"Where do I start?"*. More in
[chapter 17 of the guide](docs/guide/17-connect-your-agent.md).

## Documentation

| Document | Contents |
|---|---|
| [Installation](docs/INSTALL.md) | The ways to install it on a server, and how to choose one |
| [tejente-fleet](tejente/docs/FLEET.md) | Running several instances: create, back up, recover and hand them over |
| [Environment variables](docs/ENVIRONMENT.md) | Every variable, its default and what it does |
| [Move a network](docs/MOVE_A_NETWORK.md) ([español](docs/MOVE_A_NETWORK.es.md)) | Take a whole network to another instance, with or without a password |
| [Guide](docs/guide/README.md) | What Tejente is and how to get the most out of it, in 20 short chapters |
| [Specification](tejente/docs/SPEC.md) | What the system must do |
| [Context map](tejente/docs/CONTEXT_MAP.md) | Bounded contexts and how they relate |
| [Decisions](tejente/docs/DECISIONS.md) | Why it is built this way |
| [Glossary](tejente/docs/GLOSSARY.md) | The vocabulary |
| [Contributing](CONTRIBUTING.md) | How to send changes |

## Principles

The seven principles that decide what enters Tejente and what does not:
[PRINCIPLES.md](PRINCIPLES.md).

## License

[Business Source License 1.1](LICENSE). Each version becomes Apache 2.0 four years after its release.

Production use is free for organizations under €100,000 of annual revenue, and for personal use,
non-profits and public administrations. Above that, each instance needs an annual license, whether you
use Tejente internally or offer it to third parties.

| Annual revenue | List price | Launch offer |
|---|---|---|
| Under €100,000 | Free | Free |
| €100,000 to under €1 million | €599 / year | €399 / year |
| €1 million to under €10 million | €1,499 / year | €999 / year |
| €10 million to under €100 million | €4,499 / year | €2,999 / year |
| €100 million or more | €14,999 / year | €9,999 / year |

Renew every year, with 15 days of grace, and you keep for 3 years the offer and prices you first bought at. If a
later price or offer is better, you pay that one.

No limits on members or networks. The [license text](LICENSE) is what counts.

## Support

Tejente is provided as is, without warranty of any kind. Community support
happens in GitHub issues; there is no guaranteed response time. Paid
deployment and maintenance are available separately.

<div align="center">
<sub>Version 0.x, moving fast, built in the open.</sub>
</div>
