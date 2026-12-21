defmodule TejenteWeb.Mcp.Schemas do
  @moduledoc """
  JSON Schemas of the tools (`tools/0` names them): closed objects
  (no actor, no state, no unknown field, MC2), mandatory `requestId` on writes.
  """

  # `required` travels inside `anyOf` (ADR-049): the client validates it, and phantom_mcp — which reads
  # only a plain `required` — leaves the message to us, so the error can say how to send the field.
  def obj(properties, required \\ []) do
    schema = %{type: "object", properties: properties, additionalProperties: false}
    if required == [], do: schema, else: Map.put(schema, :anyOf, [%{required: required}])
  end

  defp str(extra \\ %{}), do: Map.merge(%{type: "string", minLength: 1, maxLength: 200}, extra)
  defp text(max), do: %{type: "string", minLength: 1, maxLength: max}
  defp date, do: %{type: "string", format: "date-time"}
  defp bool, do: %{type: "boolean"}

  defp int(min, max, extra \\ %{}),
    do: Map.merge(%{type: "integer", minimum: min, maximum: max}, extra)

  # The allowed values travel inside `anyOf`, for the same reason as `required`: phantom_mcp reads only
  # a plain `enum`, so the message with the allowed values and the way out is ours (ADR-049).
  defp enum(values), do: %{type: "string", anyOf: [%{enum: values}]}
  defp list(item, max), do: %{type: "array", items: item, maxItems: max}
  defp id, do: str()
  defp ids(max \\ 50), do: list(id(), max)
  defp tags, do: list(str(%{maxLength: 50}), 20)
  defp scope, do: obj(%{country: %{type: "string"}, language: %{type: "string"}})
  defp visibility, do: %{type: "string", pattern: "^(public|internal|role:[a-z0-9][a-z0-9-]*)$"}

  @claim_types ~w(fact rule decision definition procedure pointer)

  def request_id,
    do: %{
      type: "string",
      minLength: 8,
      maxLength: 200,
      description:
        "A new unique value (e.g. a UUID) per intended action. Send the same one to retry."
    }

  defp file,
    do:
      obj(
        %{
          name: str(),
          mediaType: str(),
          content: %{type: "string", description: "Base64 of the file."}
        },
        ["name", "mediaType", "content"]
      )

  defp target do
    %{
      oneOf: [
        obj(%{claim: id()}, ["claim"]),
        obj(%{area: id(), tag: str(%{maxLength: 50})}, ["area"]),
        obj(%{query: text(2000), areas: ids()}, ["query"])
      ]
    }
  end

  def list_areas,
    do:
      obj(%{
        action: diagram_action(),
        language: diagram_language(),
        root: id(),
        depth: int(0, 10, %{description: "Levels of sub-areas. Default 1."}),
        includePolicy: bool()
      })

  defp diagram_action,
    do:
      Map.put(
        enum(~w(diagram)),
        :description,
        "diagram: answer a picture (PNG) and a url that draws it again for 5 minutes."
      )

  defp diagram_language,
    do:
      Map.put(
        enum(~w(en es)),
        :description,
        "diagram only: the language of the labels. Default en; what people wrote is not translated."
      )

  def explore,
    do:
      obj(
        %{
          mode: enum(~w(answerable likely_gaps popular for_me to_review)),
          areas: ids(),
          context: %{type: "string", maxLength: 500},
          limit: int(1, 100, %{description: "Default 5. At most 20; 100 in to_review."}),
          list:
            Map.put(
              enum(
                ~w(proposals disputes gaps predicted skill_versions pointers pointer_revisions access)
              ),
              :description,
              "to_review only: the list to page through. Default proposals."
            ),
          cursor:
            Map.put(
              text(200),
              :description,
              "to_review only: the `nextCursor` of that list from the previous page."
            )
        },
        ["mode"]
      )

  def search,
    do:
      obj(
        %{
          question: text(2000),
          areas: ids(),
          scope: scope(),
          states: list(enum(~w(active suspect disputed expired historical)), 5),
          includeHistorical: bool(),
          limit: int(1, 50, %{description: "Default 10."})
        },
        ["question"]
      )

  def list_claims do
    obj(%{
      area: id(),
      states: list(enum(~w(active suspect disputed expired historical archived)), 6),
      claimType: enum(@claim_types),
      tag: str(%{maxLength: 50}),
      keywords:
        list(str(%{maxLength: 50}), 10)
        |> Map.put(
          :description,
          "Literal words; each one must appear in the text or the tags (case and accents ignored)."
        ),
      from: date(),
      until: date(),
      limit: int(1, 100, %{description: "Default 20."}),
      cursor: id()
    })
  end

  def trace,
    do:
      obj(
        %{
          id: id(),
          direction: enum(~w(up down both)),
          depth: int(1, 10),
          types: list(enum(~w(depends_on uses applies translates)), 4)
        },
        ["id"]
      )

  def neighbours,
    do:
      obj(
        %{
          id: id(),
          limit: int(1, 3, %{description: "Claims shown on each side. Default 3."})
        },
        ["id"]
      )

  def paths,
    do:
      obj(
        %{
          from: id(),
          to: id(),
          depth: int(1, 10, %{description: "Longest path to look for, in links. Default 10."})
        },
        ["from", "to"]
      )

  def history,
    do:
      obj(%{
        id: id(),
        area: id(),
        at: date(),
        from: date(),
        until: date(),
        includeQueries: bool(),
        openSource: bool()
      })

  def propose do
    obj(
      %{
        requestId: request_id(),
        type: enum(~w(new change note translation pointer)),
        area: id(),
        text: text(4000),
        source:
          obj(
            %{
              location: text(2000),
              mode: enum(~w(reference hybrid)),
              excerpt: %{type: "string", maxLength: 8000},
              official: bool(),
              file: file()
            },
            ["location"]
          ),
        claimType: enum(@claim_types),
        about: id(),
        pointer: obj(%{system: str(), locator: str()}, ["system", "locator"]),
        scope: scope(),
        context: ids(20),
        tags: tags(),
        validUntil: date(),
        visibility: visibility(),
        resolvesGap: id(),
        dryRun: bool()
      },
      ["requestId", "type", "area", "text", "source"]
    )
  end

  def ingest do
    obj(
      %{
        requestId: request_id(),
        area: id(),
        source: obj(%{location: text(2000), file: file(), official: bool()}),
        documentId:
          Map.put(
            id(),
            :description,
            "A document in custody, instead of source.file (see custody)."
          ),
        version: int(1, 1_000_000),
        mode: enum(~w(once pre_extracted)),
        extract: bool(),
        documentState: enum(~w(approved draft)),
        context: ids(20),
        effectiveDate: date(),
        linkTo: id(),
        claims:
          list(
            obj(
              %{
                text: text(1000),
                excerpt: text(1000),
                excerptFingerprint: %{type: "string", pattern: "^sha256:[0-9a-f]{64}$"},
                claimType: enum(@claim_types),
                tags: tags(),
                links:
                  list(
                    obj(
                      %{
                        to: %{
                          description:
                            "The position (from 0) of another claim of this call, or the id of a claim of the network you can see.",
                          oneOf: [int(0, 199), id()]
                        },
                        type: enum(~w(depends_on uses applies)),
                        reason: text(200)
                      },
                      ["to", "type"]
                    ),
                    3
                  )
              },
              ["text", "excerpt", "excerptFingerprint"]
            ),
            200
          )
      },
      ["requestId", "area"]
    )
  end

  def link do
    obj(
      %{
        requestId: request_id(),
        from: id(),
        to: id(),
        type: enum(~w(depends_on uses applies))
      },
      ["requestId", "from", "to", "type"]
    )
  end

  def dispute do
    obj(
      %{
        requestId: request_id(),
        id: id(),
        type: enum(~w(contradiction doubtful duplicate)),
        reason: text(2000),
        against: id()
      },
      ["requestId", "id", "type", "reason"]
    )
  end

  def report_gap do
    obj(
      %{
        requestId: request_id(),
        question: text(2000),
        suggestedArea: id(),
        context: %{type: "string", maxLength: 2000}
      },
      ["requestId", "question"]
    )
  end

  def subscribe do
    obj(
      %{
        requestId: request_id(),
        target: target(),
        events: list(enum(~w(change expiry dispute suspicion)), 4),
        until: date(),
        cancel: id()
      },
      ["requestId"]
    )
  end

  def list_subscriptions, do: obj(%{})

  def decide do
    obj(
      %{
        requestId: request_id(),
        ids: list(id(), 100) |> Map.put(:minItems, 1),
        except: ids(100),
        action: enum(~w(approve reject renew archive merge close_gap)),
        reason: text(2000),
        channel:
          enum(~w(stable beta))
          |> Map.put(
            :description,
            "Approving a skill version: stable (default, for everyone who sees the area) or beta (only for who asks for it)."
          ),
        level:
          enum(~w(optional recommended required))
          |> Map.put(
            :description,
            "Approving a skill version: how much the owner wants it installed. Required is shown and followed, never imposed."
          ),
        audience:
          obj(%{roles: list(str(), 50), people: list(str(), 50)})
          |> Map.put(
            :description,
            "Approving a skill version: who the skill is for. Without it, every agent with access to the area."
          ),
        deadline:
          str(%{
            description:
              "Approving a version of a required skill: the day (YYYY-MM-DD, today or later) by which agents should carry it. It only points and warns, nothing is blocked. Not for optional or recommended skills."
          }),
        validUntil: date(),
        closeReason: enum(~w(not_applicable live_data not_covered duplicate)),
        pointer: id(),
        mergeInto: id(),
        dropLinks:
          list(id(), 3)
          |> Map.put(
            :description,
            "With action approve and a single id: the claims whose suggested link to this proposal you do not want; they are dropped, then the proposal is approved."
          )
      },
      ["requestId", "ids", "action"]
    )
  end

  # Network administration (ADR-035): the `networks` use cases behind the admin screens, so a key of a
  # network admin can configure the network from MCP. The membership `admin` flag decides on every call.

  @policy_keys ~w(level ttl requiredFields officialSource forbiddenData retention delegations defaultVisibility escalationDeadline custody)

  defp policy do
    %{
      type: "object",
      additionalProperties: false,
      properties: %{
        level: enum(~w(open reviewed protected)),
        ttl: %{
          oneOf: [
            str(),
            %{type: "object", additionalProperties: %{type: "string", minLength: 1}}
          ]
        },
        requiredFields: list(str(), 50),
        officialSource: bool(),
        forbiddenData: list(%{type: "string", maxLength: 200}, 50),
        retention: list(%{type: "object"}, 50),
        delegations: list(%{type: "object"}, 50),
        defaultVisibility: visibility(),
        escalationDeadline: str(),
        custody: %{
          type: "object",
          description:
            "What custody keeps here: fileTypes (extensions or media types) and maxBytes."
        }
      },
      description:
        "The write policy of the area, as in network.json. On update it is merged over the current one: " <>
          "send only what changes, and null to remove a key. Keys: #{Enum.join(@policy_keys, ", ")}."
    }
  end

  @doc "One tool, one intention: the work to do (request 17). `action` says which."
  def work do
    link = obj(%{type: enum(~w(claim document gap work)), id: id()}, ["type", "id"])
    date = %{type: "string", format: "date-time"}

    obj(
      %{
        action: enum(~w(create search get update close)),
        requestId: request_id(),
        id: id(),
        area: id(),
        title: text(200),
        description: %{type: "string", maxLength: 4000},
        acceptance: %{type: "string", maxLength: 2000},
        priority: enum(~w(low normal high urgent)),
        dueAt: date,
        clearDue: bool(),
        assignees: list(id(), 10),
        assign: list(id(), 10),
        unassign: list(id(), 10),
        links: list(link, 20),
        addLinks: list(link, 20),
        removeLinks: list(link, 20),
        agent:
          str(%{
            maxLength: 80,
            description:
              "create, update: the agent of the assignee, by name or id (member list, agentRefs). The call names exactly one assignee."
          }),
        leaseMinutes:
          Map.put(
            int(5, 10_080),
            :description,
            "create, update: how long an agent holds the work after taking or updating it. 60 by default."
          ),
        state: enum(~w(open in_progress blocked)),
        outcome: enum(~w(done rejected obsolete)),
        branch:
          Map.put(
            enum(~w(yes no)),
            :description,
            "close: the answer of a phase of a case that asks a yes/no question."
          ),
        reason: %{type: "string", maxLength: 1000},
        claimId: id(),
        claim:
          obj(
            %{
              text: text(4000),
              source:
                obj(%{location: text(2000), excerpt: %{type: "string", maxLength: 8000}}, [
                  "location"
                ]),
              claimType: enum(~w(fact rule decision definition procedure)),
              tags: list(str(%{maxLength: 50}), 20)
            },
            ["text", "source"]
          ),
        areas: ids(),
        states: list(enum(~w(open in_progress blocked done rejected obsolete)), 6),
        assignee: str(%{description: "search: `me` or an actor id."}),
        author: str(%{maxLength: 200}),
        text: %{type: "string", maxLength: 200},
        dueBefore: date,
        link: id(),
        phase:
          Map.put(
            text(100),
            :description,
            "search: only the works of this phase of a case (the whole name, case and accents ignored)."
          ),
        limit: int(1, 100, %{description: "Default 20."}),
        cursor: str(%{maxLength: 200})
      },
      ["action"]
    )
  end

  @doc "One tool, one intention: the light entities of an area (ADR-060). `action` says which; `types` takes `op`."
  def entity do
    clearable = fn description ->
      %{type: "string", maxLength: 200, description: description}
    end

    obj(
      %{
        action: enum(~w(search get create update link unlink merge delete types)),
        op: enum(~w(list declare retire)),
        requestId: request_id(),
        id: id(),
        area: id(),
        areas: ids(),
        type:
          str(%{
            description:
              "The name of a type the owner of the area declared (entity types, op list)."
          }),
        name: text(200),
        aliases: list(text(200), 10),
        externalId:
          clearable.(
            "The id of the entity in its own system; unique per area and type. Empty clears it."
          ),
        responsible: clearable.("A member, only as an exception. Empty clears it."),
        webhookUrl:
          clearable.(
            "system types: the address of the system. Needs knowledge.entity.trust. Empty clears it."
          ),
        trusted: %{
          type: "boolean",
          description: "system types: declared trusted. Needs knowledge.entity.trust."
        },
        personKind: enum(~w(member external)),
        memberId: id(),
        documentKind: enum(~w(custody external)),
        documentId: id(),
        kind: enum(~w(generic system person document)),
        description: %{type: "string", maxLength: 500},
        reason: %{
          type: "string",
          maxLength: 1000,
          description:
            "Why, up to 1000 characters. merge needs it (say why they are the same thing) and so does delete (say why it is deleted)."
        },
        target:
          str(%{
            description:
              "link, unlink: the id of the claim, work or gap that hangs on the entity (claim_…, work_…, gap_…)."
          }),
        from: str(%{description: "merge: the entity that is absorbed and stops existing."}),
        into: str(%{description: "merge: the entity that survives and keeps everything."}),
        dryRun: %{
          type: "boolean",
          description:
            "create: check everything and list similar entities without creating anything."
        },
        alias: str(%{description: "search: exact alias."}),
        text: %{type: "string", maxLength: 200},
        limit: int(1, 100, %{description: "Default 20."}),
        cursor: str(%{maxLength: 200})
      },
      ["action"]
    )
  end

  @doc "One tool, one intention: asking for access to a door area (ADR-069). `action` says which."
  def access do
    obj(
      %{
        action: enum(~w(request list get cancel revoke)),
        requestId: request_id(),
        area:
          str(%{
            description:
              "request: the area you see as a door (the doors of a search or list_areas). list: only this area."
          }),
        reason:
          text(1000)
          |> Map.put(
            :description,
            "request: what you need the access for. revoke: why it is taken back. Never secrets or personal data."
          ),
        level:
          enum(~w(read propose))
          |> Map.put(:description, "request: read (default) or propose."),
        until:
          date()
          |> Map.put(
            :description,
            "request: optional end you ask for, ISO 8601, in the future. The owner may set another."
          ),
        id: id(),
        state: enum(~w(pending approved rejected cancelled expired)),
        limit: int(1, 100, %{description: "list: default 20."}),
        cursor: str(%{maxLength: 500})
      },
      ["action"]
    )
  end

  @doc "One tool, one intention: the pointers of an area (ADR-061). `action` says which."
  def pointer do
    clearable = fn max, description ->
      %{type: "string", maxLength: max, description: description}
    end

    obj(
      %{
        action: enum(~w(create get search update revise link unlink retire verify)),
        outcome:
          enum(~w(ok broken))
          |> Map.put(
            :description,
            "verify: ok when you checked that the pointer resolves, broken when it does not (with reason)."
          ),
        requestId: request_id(),
        id: id(),
        target:
          str(%{
            description: "link, unlink: the claim (claim_…) or entity (entity_…) that uses it."
          }),
        useNote:
          text(1000)
          |> Map.put(
            :description,
            "link: how that claim or entity uses the pointer, the concrete criterion (never the live value nor secrets)."
          ),
        reason:
          text(1000)
          |> Map.put(
            :description,
            "retire: why (it cannot be undone). verify with outcome broken: what fails."
          ),
        area: id(),
        areas: ids(),
        name: text(200),
        description: text(1000),
        destination:
          str(%{
            description:
              "create: the entity the pointer points at, entity_<id> (entity search gives it). Its type says which instructions are needed."
          }),
        mcp:
          obj(%{name: text(200), source: %{type: "string", maxLength: 500}})
          |> Map.put(
            :description,
            "create, revise: the MCP the agent uses: name, and source (where to get it). A system needs it. An empty object clears it."
          ),
        locator: clearable.(500, "create, revise: a URL or a path. Empty clears it."),
        tool:
          clearable.(
            200,
            "create, revise: the tool of the MCP the agent calls. A system needs it. Empty clears it."
          ),
        params: %{
          type: "object",
          additionalProperties: %{type: "string", maxLength: 500},
          description:
            "create, revise: text to text, at most 20 entries, e.g. {\"customer\": \"{externalId}\"}. Never secrets. {} clears it."
        },
        skill:
          obj(%{area: id(), name: str(), channel: enum(~w(stable beta))})
          |> Map.put(
            :description,
            "create, revise: a skill of the library the agent installs: area, name, channel (stable by default). It must exist, be visible to you and not be archived. An empty object clears it."
          ),
        procedure:
          clearable.(
            4000,
            "create, revise: the steps in text. A generic entity needs it; an external person or document needs it or a skill. Never secrets. Empty clears it."
          ),
        accessNote:
          clearable.(
            1000,
            "create, revise: which account gets in and who may, in words. Never secrets. Empty clears it."
          ),
        contact:
          clearable.(
            200,
            "create, revise: the e-mail or channel of an external person. It is personal data. An external person needs it. Empty clears it."
          ),
        state: enum(~w(proposed active retired rejected)),
        text: %{type: "string", maxLength: 200},
        limit: int(1, 100, %{description: "Default 20."}),
        cursor: str(%{maxLength: 200})
      },
      ["action"]
    )
  end

  @doc "One tool, one intention: the skill library (ADR-058). `action` says which."
  def skill do
    obj(
      %{
        action:
          enum(~w(setup setup-update publish list get install report retire archive reactivate)),
        requestId: request_id(),
        area: id(),
        name:
          str(%{
            description:
              "publish, get, install, report, retire, archive, reactivate: the skill, a slug such as review-plans. The skill of the network has no area: name it alone (or by id); publish refuses its name."
          }),
        version:
          str(%{
            description:
              "publish: the new version, MAJOR.MINOR.PATCH, greater than every one published. get: the version to read. install: the version to get (default: the latest approved of the channel). report: the version you carry. retire: the version to retire."
          }),
        channel:
          enum(~w(stable beta))
          |> Map.put(
            :description,
            "install, report: stable (default, for everyone) or beta (only for who asks for it)."
          ),
        sha256:
          str(%{
            description:
              "report: the hash of the package you received, as sha256:<64 hex characters>. It must be the one install gave."
          }),
        trial: %{
          type: "boolean",
          description:
            "report: true for a version you downloaded to review it; it is not an installation."
        },
        reason: text(2000),
        notes: %{type: "string", maxLength: 2000},
        file: file(),
        agent:
          obj(%{kind: str(%{maxLength: 64}), has: list(str(%{maxLength: 64}), 50)})
          |> Map.put(
            :description,
            "list, get, install, report: what you are and what you have (kind such as claude-code, has such as [\"bash\", \"python3\"]). A version that needs what you do not have is not offered to you. install and report keep it for that skill, so later calls about the same skill need not repeat it; list and get only use it for that call. Saying nothing and having nothing kept means you have nothing."
          ),
        compatibility:
          obj(%{
            agents: list(str(%{maxLength: 64}), 50),
            requires: list(str(%{maxLength: 64}), 50)
          })
          |> Map.put(
            :description,
            "publish: which kinds of agent this version is for (agents; empty is every agent) and what an agent must have (requires, such as [\"python3\"]). An agent that does not fit is not offered it and is not counted as behind."
          ),
        archived: %{
          type: "boolean",
          description:
            "list: true lists the archived skills, only for who can approve in their area."
        },
        text: %{
          type: "string",
          description: "publish: the package as text when it is only a SKILL.md."
        },
        confirm: %{
          type: "boolean",
          description:
            "publish: true once the person confirmed sending this skill. setup-update: true once the person read the exact house rules and confirmed."
        },
        houseRules: %{
          type: "string",
          maxLength: 8000,
          description:
            "setup-update: the whole text of the house rules, which replaces the current one (empty removes it). Every agent of the network reads it: no secrets and no forbidden data."
        },
        declined: %{
          type: "boolean",
          description:
            "setup: true when your person says no to the network skill; it is recorded and no package is returned."
        },
        level: enum(~w(optional recommended required)),
        audience:
          obj(%{roles: list(str(), 50), people: list(str(), 50)})
          |> Map.put(
            :description,
            "publish, only by the owner of the area: who the skill is for. Without it, every agent with access to the area."
          ),
        id: id(),
        limit: int(1, 100),
        cursor: str(%{maxLength: 200})
      },
      ["action"]
    )
  end

  def handoff do
    obj(
      %{
        action: enum(~w(send inbox reply ack)),
        requestId: request_id(),
        to: str(%{description: "send: role:<slug>, a member name, actorId or e-mail."}),
        agent: str(%{maxLength: 80}),
        claimId: id(),
        documentId: id(),
        gapId: id(),
        workId: id(),
        area: id(),
        text: %{type: "string", minLength: 1, maxLength: 2000},
        handoffId: id(),
        supersedes:
          str(%{
            description:
              "send: handoffId of your own earlier handoff, to the same recipient about the same " <>
                "thing and not yet acknowledged, that this one replaces."
          }),
        done: bool(),
        expiresInDays: int(1, 90),
        pendingOnly: bool(),
        limit: int(1, 100, %{description: "inbox: default 20."}),
        cursor:
          Map.put(
            str(%{maxLength: 500}),
            :description,
            "inbox: the nextCursor of the previous page."
          )
      },
      ["action"]
    )
  end

  @doc "One tool, one intention: keep and share files (ADR-043). `action` says which."
  def custody do
    obj(
      %{
        action: enum(~w(deposit list get share retire)),
        requestId: request_id(),
        documentId: id(),
        area: id(),
        title: str(),
        tags: tags(),
        text: %{type: "string", description: "deposit: the content of a text file."},
        url:
          str(%{
            maxLength: 2000,
            description:
              "deposit: a web or application address to share instead of text or file " <>
                "(https, http or an application link such as obsidian://). The server never opens it. " <>
                "Never put a password, key or token in it."
          }),
        description:
          Map.put(
            text(2000),
            :description,
            "deposit: what the document or link is and why it is kept."
          ),
        file: file(),
        name: str(%{description: "deposit: the file name, e.g. plan.md."}),
        # the maximum is the installation's: `PublishedSchema` adds it, the use case refuses
        size: %{type: "integer", minimum: 1},
        sha256: str(%{pattern: "^sha256:[0-9a-f]{64}$"}),
        version: int(1, 1_000_000),
        shareWith:
          list(str(), 50)
          |> Map.put(
            :description,
            "Recipients: role:<slug>, a member name or actorId (see member list), or a member's e-mail."
          ),
        unshare: list(str(), 50),
        shareUntil: date(),
        retainUntil: date(),
        sharedWithMe: bool(),
        since: date(),
        tag: str(%{maxLength: 50}),
        limit: int(1, 100, %{description: "list: default 20."}),
        cursor: id()
      },
      ["action"]
    )
  end

  def get_claim,
    do:
      obj(
        %{
          id: id(),
          includeEvidence:
            Map.put(
              bool(),
              :description,
              "Also give the literal text of the documents the claim was taken from (evidence, not approved)."
            )
        },
        ["id"]
      )

  def list_imports,
    do:
      obj(%{
        limit: int(1, 100, %{description: "Default 10."}),
        cursor:
          Map.put(str(%{maxLength: 500}), :description, "The nextCursor of the previous page.")
      })

  def move_claim do
    obj(
      %{
        requestId: request_id(),
        id: id(),
        area: id(),
        reason: text(2000)
      },
      ["requestId", "id", "area", "reason"]
    )
  end

  def expect_questions do
    obj(
      %{
        requestId: request_id(),
        area: id(),
        questions: list(text(500), 20) |> Map.put(:minItems, 1)
      },
      ["requestId", "area", "questions"]
    )
  end

  def update_gap do
    obj(
      %{
        requestId: request_id(),
        ids: list(id(), 50) |> Map.put(:minItems, 1),
        action: enum(~w(assign)),
        area: id()
      },
      ["requestId", "ids", "action", "area"]
    )
  end

  def manage_areas do
    obj(
      %{
        action: enum(~w(list create update retire)),
        areaId: id(),
        id: id(),
        parent: id(),
        owner: str(),
        steward: str(),
        description: %{
          type: "string",
          maxLength: 1000,
          description:
            "What the area is for and what to store in it. An empty text on update removes it."
        },
        visibility:
          Map.put(
            enum(~w(invisible discoverable open)),
            :description,
            "update: what the area shows to whoever has no permission on it: invisible (it does not exist for them), discoverable (they are told it exists, who owns it and that there is knowledge about their question, never its content) or open (they read it). Only the owner of the area or an admin of the network may set it, and it travels alone in the call."
          ),
        policy: policy(),
        version: int(0, 1_000_000_000),
        reason:
          Map.put(
            text(500),
            :description,
            "update with visibility: why the level changes; it stays in the history."
          ),
        confirm: str()
      },
      ["action"]
    )
  end

  def member do
    obj(
      %{
        action:
          enum(
            ~w(list get invite create update reset_password remove resend_invitation revoke_invitation settings)
          ),
        actorId: id(),
        email: %{type: "string", format: "email", minLength: 1, maxLength: 200},
        kind: enum(~w(person agent)),
        roles: list(str(), 20),
        admin: bool(),
        invitationId: id(),
        confirm: str(),
        reason:
          Map.put(
            text(500),
            :description,
            "update and remove: why, up to 500 characters, kept in the admin log. Required to add role:admin."
          ),
        name: %{
          type: "string",
          maxLength: 60,
          description: "update: how the member is called in this network; empty removes it."
        },
        showMemberEmails: bool(),
        emailDocumentNotices: bool(),
        requestId: Map.put(request_id(), :description, "create: required."),
        revokeAgents:
          Map.put(
            bool(),
            :description,
            "reset_password: also revoke the person's keys and connections. Default false."
          )
      },
      ["action"]
    )
  end

  def admin_log do
    obj(
      %{
        action: enum(~w(list)),
        actorId: Map.put(id(), :description, "Only what this member did or had done to them."),
        event:
          enum(~w(invitation.sent invitation.resent invitation.revoked member.added member.updated
                  member.removed settings.changed password.reset role.assigned role.unassigned
                  role.expired agent.revoked)),
        from: %{type: "string", format: "date-time", description: "Entries at or after it."},
        until: %{type: "string", format: "date-time", description: "Entries at or before it."},
        cursor: Map.put(id(), :description, "The nextCursor of the previous page."),
        limit: int(1, 100, %{description: "Default 20."})
      },
      ["action"]
    )
  end

  def agent_key do
    obj(
      %{
        action: enum(~w(list revoke)),
        actorId: Map.put(id(), :description, "list: only the agents of this member."),
        cursor: Map.put(id(), :description, "list: the nextCursor of the previous page."),
        limit: int(1, 100, %{description: "list: default 20."}),
        id: Map.put(id(), :description, "revoke: the id of the agent, from list."),
        kind:
          Map.put(
            enum(~w(key connection)),
            :description,
            "revoke: the kind of the agent, from list."
          ),
        confirm: Map.put(str(), :description, "revoke: the same id again."),
        reason:
          Map.put(
            text(500),
            :description,
            "revoke: why, kept in the admin log."
          )
      },
      ["action"]
    )
  end

  def role do
    level = enum(~w(read propose write decide owner))
    visibility = enum(~w(invisible discoverable open))

    obj(
      %{
        action: enum(~w(list get create update archive assign unassign effective preview)),
        id: Map.put(id(), :description, "The role: role:<slug>."),
        actorId:
          Map.put(
            id(),
            :description,
            "assign, unassign: the member to change. effective: the member to explain (person or agent, or your own API key id); defaults to you. preview grant_role/revoke_role: the member to change."
          ),
        area:
          Map.put(
            id(),
            :description,
            "effective: one area; leave it out for every area you may see."
          ),
        change:
          Map.put(
            enum(~w(update_role grant_role revoke_role archive_role)),
            :description,
            "preview: the change to simulate without applying it."
          ),
        roles:
          list(str(), 20)
          |> Map.put(
            :description,
            "assign, unassign, preview grant_role/revoke_role: the roles to give or take away, role:<slug>."
          ),
        until:
          Map.put(
            date(),
            :description,
            "assign, preview grant_role: ISO 8601 date-time when the role ends (in the future). Leave it out and the role does not expire."
          ),
        name: %{type: "string", minLength: 1, maxLength: 60},
        description: %{type: "string", maxLength: 500},
        template:
          Map.put(
            enum(~w(admin member reader external_collaborator)),
            :description,
            "create: the birth template the role starts from."
          ),
        matrix:
          list(obj(%{area: id(), level: level}, ["area", "level"]), 200)
          |> Map.put(
            :description,
            "create: the level of the role in each area; an area left out is not granted."
          ),
        set:
          list(obj(%{area: id(), level: level, visibility: visibility}, ["area"]), 200)
          |> Map.put(
            :description,
            "update (also preview update_role): level of the role in an area, and/or the visibility of the area."
          ),
        unset:
          list(obj(%{area: id(), what: enum(~w(level visibility))}, ["area"]), 200)
          |> Map.put(
            :description,
            "update (also preview update_role): what to remove in an area: the role's level (default) or the visibility set."
          ),
        state: enum(~w(active archived)),
        limit: int(1, 100, %{description: "list and effective: default 20."}),
        cursor:
          Map.put(id(), :description, "list and effective: the nextCursor of the previous page."),
        reason:
          Map.put(
            text(500),
            :description,
            "archive: why. assign, unassign: why; required to grant role:admin."
          ),
        requestId:
          Map.put(
            request_id(),
            :description,
            "create, update: required. assign, unassign: repeat the same value to retry without doing it twice."
          )
      },
      ["action"]
    )
  end

  def help, do: obj(%{tool: str(), action: str()})

  def listen do
    obj(
      %{
        action: enum(~w(install start)),
        client: enum(~w(claude-code other)),
        minutes: int(1, 60, %{description: "start: how long to listen. Default 60."})
      },
      ["action"]
    )
  end

  @doc "One tool, one intention: the workflow template of an area (ADR-080). `action` says which."
  def workflow do
    obj(
      %{
        action:
          enum(
            ~w(create get list update archive case-start case-get case-search status case-attach case-resume
               case-cancel diagram case-diagram)
          ),
        requestId: request_id(),
        id:
          Map.put(
            id(),
            :description,
            "get, update, archive, diagram: the workflow, workflow_<id>."
          ),
        area:
          Map.put(
            id(),
            :description,
            "create: the area of the workflow. get, case-start, diagram: instead of id. list, case-search, status: only this area."
          ),
        name:
          Map.put(text(200), :description, "create, update: the workflow. case-start: the case."),
        description: text(1000),
        phases:
          list(workflow_phase(), 30)
          |> Map.put(
            :description,
            "create, update: every phase of the workflow, in order; a case starts at the first one. update replaces the whole list."
          ),
        reason: Map.put(text(1000), :description, "archive, case-cancel: why."),
        target:
          obj(%{type: enum(~w(claim document pointer)), id: id()}, ["type", "id"])
          |> Map.put(:description, "case-attach: what to hang from the case."),
        states:
          Map.put(
            list(enum(~w(open done cancelled)), 3),
            :description,
            "case-search: only cases in these states."
          ),
        text: Map.put(text(200), :description, "case-search: words in the name of the case."),
        limit: int(1, 100, %{description: "Default 20."}),
        cursor: str(%{maxLength: 200}),
        archived: Map.put(bool(), :description, "list: true lists the archived ones instead."),
        language:
          Map.put(
            enum(~w(en es)),
            :description,
            "diagram, case-diagram: the language of the labels. Default en; what people wrote is not translated."
          )
      },
      ["action"]
    )
  end

  defp workflow_phase do
    obj(%{
      name: Map.put(text(100), :description, "Unique in the workflow: others point at it."),
      responsible:
        obj(%{person: id(), agentOf: id(), role: id()})
        |> Map.put(
          :description,
          "Exactly one: person (actor id), agentOf (an agent of that person) or role (role:<slug>)."
        ),
      closes: Map.put(text(2000), :description, "What the phase asks to close."),
      workTitle: Map.put(text(200), :description, "Template of the title of the work."),
      workDescription:
        Map.put(text(4000), :description, "Template of the description of the work."),
      next: Map.put(text(100), :description, "Name of the next phase. Not with branches."),
      branches: %{
        type: "array",
        description:
          "A yes/no question instead of next: one branch with answer yes and one with answer no; without to, the workflow ends there.",
        items: obj(%{answer: enum(~w(yes no)), to: text(100)})
      },
      expectedTime:
        Map.put(
          text(20),
          :description,
          "ISO 8601 date duration, e.g. P2D or P1W, counted from when the work is taken."
        ),
      onOverdue:
        Map.put(
          enum(~w(notify reopen)),
          :description,
          "With expectedTime, what a late work gets: notify (default), or reopen, only for a role phase, to give it back to the role."
        ),
      blockedExit:
        Map.put(
          text(100),
          :description,
          "Name of the phase it goes to when blocked: a rescue phase or an earlier one. The only way back."
        ),
      blockedHandoff:
        obj(%{person: id(), role: id()})
        |> Map.put(
          :description,
          "Instead of blockedExit: exactly one person or role that gets a handoff when the phase is blocked."
        ),
      requiresApproval: bool()
    })
  end

  def pending do
    obj(%{
      action: diagram_action(),
      language: diagram_language(),
      summary: bool(),
      types:
        list(
          enum(
            ~w(decision handoff expiring gap work document skill_update access pointer workflow case)
          ),
          11
        ),
      area: id(),
      phase:
        Map.put(
          text(100),
          :description,
          "Only the work items of works of this phase of a case (the whole name, case and accents ignored)."
        ),
      limit: int(1, 100, %{description: "Default 20."}),
      cursor: str()
    })
  end

  # The schema a tool validates its input with (ADR-049): the same map the Router advertises, so the
  # error a model reads and the contract it was given cannot drift apart.
  @builders %{
    whoami: :whoami,
    list_areas: :list_areas,
    explore: :explore,
    search: :search,
    list_claims: :list_claims,
    trace: :trace,
    neighbours: :neighbours,
    paths: :paths,
    history: :history,
    propose: :propose,
    ingest: :ingest,
    link: :link,
    dispute: :dispute,
    report_gap: :report_gap,
    subscribe: :subscribe,
    list_subscriptions: :list_subscriptions,
    decide: :decide,
    get_claim: :get_claim,
    list_imports: :list_imports,
    update_gap: :update_gap,
    expect_questions: :expect_questions,
    move_claim: :move_claim,
    manage_areas: :manage_areas,
    custody: :custody,
    handoff: :handoff,
    work: :work,
    skill: :skill,
    entity: :entity,
    pointer: :pointer,
    workflow: :workflow,
    access: :access,
    member: :member,
    agent_key: :agent_key,
    admin_log: :admin_log,
    role: :role,
    help: :help,
    listen: :listen,
    pending: :pending
  }

  @doc "The names of every tool with an input schema."
  def tools, do: Map.keys(@builders)

  @doc "The input schema of `tool`, as advertised to the client."
  @spec input(atom()) :: map()
  def input(tool), do: apply(__MODULE__, Map.fetch!(@builders, tool), [])

  def whoami, do: obj(%{})
end
