# SPEC index — Tejente

Read this instead of the whole of `docs/SPEC.md`: find the rows your task touches, then read only those sections.

A row's **Section** is the start of its heading in `SPEC.md`. To print one section:

    awk -v s="propose" '/^##+ /{t = $0; sub(/^#+ /, "", t); p = index(t, s) == 1} p' docs/SPEC.md

For one requirement: `grep -n '\*\*PR3\*\*' docs/SPEC.md`. For one decision: `grep -n 'ADR-025' docs/DECISIONS.md`.

- **Apps** (without the `tejente_` prefix) are those with a test named after one of the row's ids. It is a hint, not
  the full list of code involved; empty means no test name matched.
- Some prefixes repeat across sections (`CL`, `AD`, `AR`): quote the section together with the id.
- When you add or rename a section in `SPEC.md`, update its row here in the same commit.

| Section | R-ids | ADRs | Apps |
|---|---|---|---|
| Knowledge context (group) |  |  |  |
| Claim lifecycle | CL1–6 | 005 | accounts, knowledge, web |
| propose | PR1–12 | 005, 025, 052 | knowledge |
| decide | DE1–34 | 005, 006, 017, 134, 135, 140 | knowledge, web |
| merge | ME1–3 | 018 | knowledge |
| dispute | DI1–10 | 006, 140 | knowledge |
| link | LI1–4 | 008, 017 | knowledge |
| search and retrieve | SE1–9 | 007, 022, 039, 040, 041 | knowledge, web |
| report_gap and gaps | GA1–12 | 008, 029, 038, 039, 139 | knowledge, web |
| Transactions and notices | TX1–4 | 004, 009 | knowledge |
| Background processes | BG1–5 | 010, 026 | knowledge |
| trace and history | TH1–6 | 011, 071 | knowledge |
| subscribe and list_areas | SU1–6 | 012 | knowledge |
| explore | EX1–5 | 014, 029, 038 | knowledge |
| Review queue | RQ1–4 | 025 | knowledge, web |
| ingest | IN1–8, IN13–18, IN21–23 (IN19–20 under Evidence) | 015, 026, 028, 098, 099, 101 | knowledge, web |
| Embeddings | EM1–3 | 019, 027 | knowledge |
| Visibility on writes | VI1 | 025 | knowledge |
| Concurrency | CC1–3 | 017, 023 | knowledge |
| Stores | ST1–5 | 020, 039 | knowledge |
| Networks context |  | 031, 032 |  |
| Tenancy | TN1–14 | 119 | knowledge, networks, networks_contracts, web |
| Identity and access | ID1–6 | 024, 032, 047 | knowledge, networks |
| MCP server | MC1–39 | 024, 030, 049, 053, 071, 093, 096, 112, 123, 124, 126 | accounts, knowledge, networks, web |
| External adapters | AD1–13 | 026, 027, 057, 102, 105, 108 | knowledge, web |
| Event bus | R5–6, BUS1–3 |  | event_bus |
| Web | R7–8, R10–12 |  | web |
| Architecture | R9 |  |  |
| Accounts context (identity) | AUTH1–23 | 034, 113 | accounts, networks, web |
| Knowledge authorization and API keys | AU1–8 | 034 | web |
| Inbox administration through MCP | IB1–3 | 037 | web |
| Network audit and administration tools | LC1–3, LS1, DU1 | 042 | knowledge, web |
| Web (Part D) — LiveView in the style of the cajetín mock-ups | WB1–16, WB20–24 | 117, 135 | knowledge, networks, web |
| Area and member administration | AR1–7, MB1–4, ML1–10, IV1–4, WB17–19, AD1–2 | 035, 036, 115, 116, 118 | knowledge, knowledge_contracts, networks, web |
| Network administration through MCP | MAN1–13 | 031, 035, 042, 076 | web |
| Custody | CU1–37 | 043, 091, 092, 094, 105, 111 | knowledge, web |
| Member directory | MB5–9 | 044 | web |
| API key editing | AU9–13 | 045 | accounts, web |
| Handoff | HO1–16 | 046, 070 | knowledge, web |
| Input errors | IE1–7 | 049, 097 |  |
| Ingest remnants | IR1–3 | 050 |  |
| Image deployment | IMG1–5 | 051 |  |
| Server installation with Docker Compose | INS1–5 (checked by `deploy/smoke.sh`, not by ExUnit) | 106 |  |
| Installer and `tejente` command | INS8–12 (checked by `deploy/tejente_test.sh`, `deploy/install_test.sh` and `deploy/install_e2e.sh`) | 109 |  |
| Backup, restore, update and rollback | INS13–17 (checked by `deploy/tejente_test.sh` and `deploy/recovery_e2e.sh`) | 110 |  |
| Nightly encrypted backups in another place | INS18–22 (checked by `deploy/tejente_test.sh` and `deploy/recovery_e2e.sh`) | 150 |  |
| tejente-fleet: published with each release, its guide and its real test | FL1–23 (checked by the scripts in `deploy/`) | 151 |  |
| Release files and multi-architecture image | INS6–7, IMG1–2 (checked by `deploy/*_test.sh`, `deploy/smoke.sh` and `image.yml`) | 107 |  |
| AI metering, budgets and credit | AI1–9, AIK1–11 | 048, 120, 128 | knowledge, networks, web |
| Open registration | OR1–21 | 121, 128 | accounts, networks, knowledge, web |
| Legal texts of the instance and their acceptance | LT1–18 | 122 | accounts, web |
| Map as a graph | F8a, MG1–12 | 071 | knowledge, web |
| Evidence under the claims | EV1–17, IN19–20 | 098, 099, 101 | knowledge, web |
| Gaps as the cold-start instrument | GP1–12 | 048 | knowledge, web |
| Moving a claim | MV1–5 |  | knowledge, web |
| OAuth with Boruta and e-mail + PIN | OA1–10 | 127 | accounts, web |
| Work | WK1–47 | 088, 133, 137 | knowledge, web |
| Skill library | SK1–22, SK25–42 | 058, 136 | knowledge, web |
| Network skill (SPRINT-065, ADR-083, work `work_7ff6d460-…`) | SS1–28 | 083, 084, 085, 086, 088, 162 | knowledge, web |
| Web redesign | UX1–5, DQ1–4, VF1–3, FD1–5, FT1–6, AC1–7, RO1–8, AK1, CN1–6, PWR1–7, CL1–8, NS1–7, AH1–8 | 076 | accounts, knowledge, networks, web |
| F7d — Agentes tab (AG) | AG1–8 |  | accounts, web |
| Accessibility pass (F8b) | AX1–5 |  | web |
| Languages |  | 059 |  |
| Instance onboarding: language and system check | ON1–9 | 048, 059 | event_bus, knowledge, web |
| Instance onboarding: first network and its administrator | ON10–18 | 032 | accounts, networks, web |
| Instance onboarding: confirmed e-mail, test mail and commands | ON37–40 | 114 | accounts, web |
| Network onboarding: welcome and first invitations | ON19–27 | 032 | networks, web |
| Network onboarding: name the agent, listen and see it connected | ON28–36 | 032 | web, accounts |
| Network onboarding: the first area and the agent first | ON41–42 | 129 | networks, web |
| Onboarding: the agent leads to the first useful answer | OG1–10 | 130 | knowledge, networks, web |
| Entities | EN1–38 | 060, 144, 163 | knowledge, web |
| Pointers | PT1–16 | 049, 061 | knowledge, web |
| Cut 2 of 4 (SPRINT-025, ADR-062): links, answers, retiring and the old pointer claims | PT17–35 | 062 | knowledge, web |
| Cut 4 of 4 (SPRINT-027, ADR-064): suggestions, deletion of the destination and acceptance of the work | PT36–43 | 064 | knowledge, networks |
| Roles and permissions, cut 1 | RP1–12 | 065 | networks, web |
| Roles and permissions, cut 2 | RP13–17 | 065 | knowledge, networks, web |
| Roles and permissions, cut 3 | RP18–23 | 066 | web |
| Roles and permissions, cut 4 | RP24–27 | 067 |  |
| Discoverable permissions, cut 1 | DS1–9 | 049, 068 | networks, web |
| Discoverable permissions, cut 2: governed access requests | AR1–9 | 069 | knowledge, knowledge_contracts, networks, web |
| Discoverable permissions, cut 3: acceptance and no leak | NL1–8 | 071 | knowledge, web |
| Pending, cut 1: the tool and its sources | PN1–11 | 072 | knowledge, web |
| Pending, cut 2: the prepared tray | PN12–27 | 073, 087, 088 | knowledge, web |
| Admin log | ADM1–6 | 078 | networks, web |
| Workflow templates | WF1–11 | 080 | knowledge, web |
| Workflow cases | WF12–24 | 081 | knowledge, web |
| Workflow timing, blocked routes and the case panel | WF25–32 | 082 | knowledge, web |
| Resuming a stuck case | WF33–36 | 087 | knowledge, web |
| Moving a case to the approved version | WF55–68 | 131 | knowledge, web |
| Works, gaps and entities hanging from a case | WF69–78 | 132 | knowledge, web |
| Phase times of the cases of a workflow | WF79–85 | 082 | knowledge, web |
| Following workflows and cases | WF37–38 | 082 | knowledge, web |
| Following a workflow by e-mail | WF39–54 | 125 | knowledge, web |
| Lists up to 100 per page | PG1–6 | 089 | knowledge, networks, web |
| Counters without loading | PF1–44 | — | knowledge, web |
| Server-rendered diagrams | DG1–17 | 090 | knowledge, web |
| Contract suite coverage | CT1–6 | 095 | knowledge |
| One-time secrets | OS1–33 | 103, 104 | knowledge, web |
| What changed since a date: catch_up | CH1–19 | 138 | knowledge, web |
| Whom to ask: who_knows | WN1–15 | 139 | knowledge, web |
| External systems | XS1–13 | 141 | knowledge, shared, web |
| Notices to external systems | XN1–13 | 142 | knowledge, web |
| A phase done by an external system | XP1–16 | 143 | knowledge, web |
| Forms of an area and their submissions | FM1–80 | 150, 151, 152, 153 | knowledge, web |
| The package of a network | NP1–19 | 156, 157, 161 | knowledge, networks, shared |
| The export of a whole network | NX1–22, TN6 | 157, 160 | knowledge, networks, shared, web |
| The import of a whole network, and who waits | NI1–27 | 158, 159, 160 | knowledge, networks, shared, web |
