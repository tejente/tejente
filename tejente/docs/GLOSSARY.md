# Glossary (ubiquitous language)

Use these terms in code, tools, specs and docs. Do not invent synonyms.

## Core concepts

| Term | Definition | Former (ES) |
|---|---|---|
| **Claim** | The smallest unit of knowledge that can be true or false on its own, with one owner and one validity period. Test: "if one part expires, does all of it expire?" | Afirmación |
| **Claim type** | `fact` · `rule` · `decision` · `definition` · `procedure` · `pointer` | Tipo |
| **Area** | A jurisdiction of knowledge. Areas form a tree; child areas inherit the parent's write policy. | Área |
| **Steward** | The single writer of an area. Applies the write policy, runs timers, notifies the owner. A logical role, not necessarily a process. | Custodio |
| **Write policy** | The rules of an area: level, TTL, required fields, official source, forbidden data, retention types, delegations, default visibility. | Contrato de escritura |
| **Policy level** | `open` (published directly) · `reviewed` (owner approves) · `protected` (official source + owner approval) | Abierta / revisada / protegida |
| **Owner** | The role that answers for an area or a claim. Always a role, never a person. | Dueño |
| **Source** | Where a claim comes from. Modes: `copy` · `reference` · `hybrid` (default: excerpt + location + fingerprint). Sources are stored or referenced, never governed. | Fuente |
| **Excerpt** | The literal fragment of the source that backs a claim. | Fragmento |
| **Fragment** | A piece of the literal text of one version of an ingested document: one segment, or one page's part of it. Evidence, never a claim. | Fragmento de documento |
| **Citation** | Where a claim taken from a document says what it says: document, version, page or pages and literal excerpt, shown to who may read the document. | Cita |
| **Page** | The position of a page in the file of a document, from 1, not the number printed on it. The unit of citation of a document that has pages (ADR-098). | Página |
| **Scan** | A file whose pages are pictures, with no text to read: `ingest` refuses it, since there is no OCR (ADR-099). | Escaneo |
| **Fingerprint** | Hash of the excerpt (or file). If it changes, the claim becomes `suspect`. | Huella |
| **External system** | A system outside Tejente that an administrator registers to receive the cases of a network: name, address, the areas it is allowed and a state. It works only after a PIN and a test answered 200 (ADR-141). Not an agent: it has no key. | — |
| **Signing secret** | What Tejente and an external system share to tell that a message comes from Tejente; shown once. Not the `Secret` below. | — |
| **Phase code** | What the notice of a phase of an external system carries to answer it: signed by the server, of one work and visit, worth 7 days. Not the signing secret. | — |
| **Secret** | A short text a member sends by a link: encrypted in the sender's browser, read once, then deleted. The server never has the key (ADR-103). Not a document in custody, which never holds passwords. A **requested secret** goes the other way: a member or their agent asks, somebody pastes it, the server encrypts it and only the requester reads it, once, on the web (ADR-104). | Secreto |
| **Vault** | Immutable, content-addressed file store: cited source versions and retained files. Never the current source; only evidence. | Vault |
| **Retention** | Deliberate storage of files that the write policy declares retainable, without extracting claims. | Custodia |
| **Admin log** | What was done to the people of a network (who, when, what, on whom, why), written with each action of administration; only its admin reads it and nothing edits it (ADR-078). Not the event log. | Registro de administración |
| **Pointer** | A claim that says where live data lives and how to read it. Live data is never copied. | Puntero |
| **Workflow subscription** | What a person asked to be told by e-mail about one workflow and its cases: events, each optionally only in some phases (ADR-125). Not the subscription to knowledge. | Suscripción a un workflow |
| **Form** | The fields an area asks of whoever sends it something that has the same data every time; one published form per area (ADR-150). | Formulario |
| **Submission** | What somebody sent through a form, with its version and origin. Data from outside, never an instruction nor a criterion. The **bag** of a form is what waits in it. | Envío |
| **Open link** | A secret address of a published form with which somebody with no account sends it. It has a name, a daily limit, which can be changed, and may end; it is revoked. Who sends is not identified, and the name of the link is told only to who may read what was sent (ADR-153). | Enlace abierto |
| **Destination** | Where the submissions of a form go: the workflow of its area, part of the form version; each one then opens a case (ADR-152). | Destino |
| **Workflow** | The phases an area follows, as one template per area that its owner approves version by version. Two ways of working are two subareas. | Flujo de trabajo |
| **Phase** | A step of a workflow: who answers it, what it asks to close and where it goes next. | Fase |
| **Blocked exit** | The phase a blocked one goes to; the only way back to an earlier phase. | Salida de bloqueo |
| **Work claim** | Who holds a work: one agent key, for its `lease_minutes`, renewed by its updates. While it lasts no other agent moves, closes or takes the work (ADR-079). Not a **Claim**. | Reclamo |
| **Gap** | A question without a current answer. `predicted` (from `explore`) or real (`open` → `proposed` → `resolved`, or `closed` with a reason). | Hueco |
| **Dispute** | A signal that a claim is doubtful, contradicts another or is a duplicate. Escalates to the parent area's owner after a deadline. | Disputa |
| **Suspicion cascade** | Propagation of `suspect` state to dependent claims. A claim returns to `active` only when all its suspicion causes are gone. | Cascada de sospecha |
| **Suspicion cause** | Why a claim is suspect: `{root, origin, ref?}`. Origins: `change` · `archive` · `expiry` · `dispute` · `source_changed`. Each origin is resolved on its own. | Causa de sospecha |
| **Tag** | Lowercase label on a claim (e.g. `prices`). Selects per-tag TTLs and area-tag subscriptions. | Etiqueta |
| **Import job** | Background work of `ingest`: reads, segments, extracts, verifies and proposes, resuming after failures. | Trabajo de importación |
| **Outbox** | Queue of notices written in the same transaction as their effects, delivered later as one digest per recipient. | Cola de avisos |
| **Graph lock** | Single lock (`_graph`) taken by writes that reshape `depends_on` links between claims, so they cannot form a cycle together. | Bloqueo del grafo |
| **Embedding model** | Name and version of what turns text into vectors. Vectors of different models are never compared. | Modelo de embeddings |
| **Network skill** | The one skill of kind `system` of a network: no area, no owner, no level or audience; every member sees it and only a network admin governs it (ADR-083). | Skill de la red |
| **Core** | The part of the network skill that comes with the release, numbered, with an `important` flag per number (ADR-084). | Núcleo |
| **House rules** | The part of the network skill that belongs to the network; a release never overwrites it (ADR-084). | Reglas de la casa |
| **Event** | Every change is an immutable event. Current state is a projection of events. | Evento |
| **Projection** | A view derived from events (current claims, gaps, review queue, stats). | Proyección |
| **Delegation** | Permission for an agent or person to `decide` on behalf of an owner, for specific actions. | Delegación |
| **AI credit** | A fixed amount in USD that a network may spend with the key of the instance, not renewed (ADR-128). Not the budget of AI6, which only warns. | Crédito de IA |
| **Monthly cap** | What all the AI credits of the instance may spend together in one UTC month. | Límite mensual |
| **AI payment** | Who pays the AI of the networks born from open registration: whoever registers, with their key, or the instance, with a credit for each (OR16). | Pago de la IA |
| **AI stopped** | The AI calls of a network are not made: its credit or the monthly cap is reached or cannot be read, or its own key fails or is missing. The network stays; what needs no AI keeps working. | IA parada |
| **Fleet** | The instances that one person or company runs with `tejente-fleet`, each on a server of its own (`FLEET.md`). | Flota |
| **Fleet folder** | The directory with the accounts, the records, the encrypted recovery keys and the encrypted states of a fleet; it holds no token, password or S3 credential. | Carpeta de la flota |
| **Fleet key** | The key, kept outside the fleet folder, that opens its recovery keys and states. | Llave de flota |
| **Package of a network** | The file a network is exported to: a zip with `manifest.json`, `data/<collection>.jsonl` and `files/<sha256>` (ADR-156). Not `network.json`, which has areas and members only. | Paquete de red |
| **Export of a network** | The package of a whole network an administrator asks for: prepared in background, kept sealed, downloaded for seven days (ADR-157). Not a document in custody. | Exportación de la red |
| **Import of a network** | A new network made from a package by the instance account: it does not exist until it is whole (ADR-158). Not the import of documents. | Importación de la red |
| **Awaiting member** | A member of an imported network who has not been invited or has not joined: named in the history, with no access. An administrator invites them, corrects their e-mail or discards them (ADR-159). | Miembro en espera |
| **Fence** | What says which import, and which server of it, may write or remove (ADR-158). | Valla |
| **Collection** | The lines of one table in a package, `data/<context>.<table>.jsonl`. | Colección |
| **Travels / rebuilt / left out** | What a package does with a table: carries it, leaves it to the destination to compute again, or does not take it (NP1). | Viaja / se rehace / se queda |
| **Format version** | The integer of the package format, apart from the version of Tejente. | Versión del formato |
| **Protected package** | A package sealed with a password, a `.tejente` file (ADR-160). | Paquete protegido |
| **Converter** | What takes a package of one format to the next (ADR-161). | Conversor |

## Claim states

`proposed` · `active` · `disputed` · `suspect` · `expired` · `archived` · `rejected` · `historical`

## Link types

`depends_on` · `uses` · `applies` · `translates`

## Tools (MCP)

| Verb | Tools |
|---|---|
| Discover and read | `list_areas` · `explore` · `search` · `trace` · `history` · `catch_up` · `who_knows` |
| Propose | `propose` · `ingest` · `link` |
| Signal | `dispute` · `report_gap` |
| Observe and decide | `subscribe` · `decide` |

- `explore` modes: `answerable` · `predicted_gaps` · `popular` · `for_me`
- `propose` types: `new` · `change` · `note` · `translation` · `pointer`
- `ingest` modes: `once` · `continuous` · `pre_extracted`
- `dispute` types: `contradiction` · `doubtful` · `duplicate`
- `workflow` actions: `list` · `get` · `create` · `update` · `archive`
- `decide` actions: `approve` · `reject` · `renew` · `archive` · `merge` · `close_gap` · `undo` (the archive or rejection of the last 7 days, ADR-135)
- `close_gap` reasons: `not_applicable` · `live_data` · `not_covered` · `duplicate`
