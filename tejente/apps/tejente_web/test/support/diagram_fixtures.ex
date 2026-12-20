defmodule TejenteWeb.Test.DiagramFixtures do
  @moduledoc "Views of workflows and cases as their use cases answer them, to draw them in tests."

  @names %{"marta" => "Marta Vidal", "pedro" => "Pedro Soler", "ana" => "Ana Ruiz"}

  def names, do: @names

  def opts(extra \\ []),
    do: Map.merge(%{names: @names, date: ~D[2026-12-20], max_lines: nil}, Map.new(extra))

  defp phase(name, responsible, closes, extra),
    do:
      Map.merge(
        %{name: name, responsible: responsible, closes: closes, requires_approval: false},
        extra
      )

  defp area(id, parent, extra),
    do:
      Map.merge(
        %{
          id: id,
          parent: parent,
          level: 0,
          owner: "role:sales-lead",
          counts: %{active: 3, suspect: 0, open_gaps: 1, open_works: 2}
        },
        extra
      )

  @doc "A map as `list_areas` answers it: two branches, a door and a child of an area not listed."
  def area_map do
    %{
      id: nil,
      areas: [
        area("delivery", nil, %{owner: "ana", description: "How we ship what was sold."}),
        area("offers", nil, %{description: "Offers to clients and their terms."}),
        %{
          id: "payroll",
          parent: nil,
          level: 0,
          owner: "marta",
          visibility: "discoverable",
          description: "Never drawn."
        },
        area("returns", "delivery", %{
          counts: %{active: 1, suspect: 2, open_gaps: 0, open_works: 0}
        }),
        area("orphan", "secret", %{})
      ]
    }
  end

  @doc "A map of `count` areas with long descriptions."
  def big_map(count) do
    description = String.duplicate("What belongs here and what does not. ", 20)

    %{
      id: nil,
      areas: for(i <- 1..count, do: area("area-#{i}", nil, %{description: description}))
    }
  end

  defp item(type, id, urgency, label, text, extra \\ %{}) do
    Map.merge(
      %{
        type: type,
        id: id,
        area: "offers",
        summary: text,
        since: ~U[2026-12-12 10:00:00Z],
        urgency: urgency,
        closes_with: %{tool: "work", action: "close"},
        view: %{label: label, text: text}
      },
      extra
    )
  end

  @doc "A tray as `pending` answers it with the views: what blocks first, then the rest."
  def tray do
    handoff =
      item(:handoff, "handoff_1", :blocks, :handoff, "Look at the Acme offer", %{
        view: %{label: :handoff, text: "Look at the Acme offer", by: "pedro"},
        closes_with: %{tool: "handoff", action: "ack"}
      })

    works = [
      item(:work, "work_1", :expires, :late_work, "Send the offer", %{
        expires_at: ~U[2026-12-15 10:00:00Z]
      }),
      item(:work, "work_2", :normal, :work, "Draft the terms", %{area: "delivery"})
    ]

    %{
      who: "marta",
      key: "laptop",
      totals: %{total: 3},
      groups: [
        %{type: :handoff, urgency: :blocks, total: 1, items: [handoff]},
        %{type: :work, urgency: :expires, total: 2, items: [hd(works)]},
        %{type: :work, urgency: :normal, total: 2, items: tl(works)}
      ]
    }
  end

  @doc "A tray of `total` items of which `shown` are on the page, with long texts."
  def big_tray(shown, total) do
    text = String.duplicate("A very long line of work that somebody has to do. ", 12)

    items = for i <- 1..shown, do: item(:work, "work_#{i}", :normal, :work, "#{i} #{text}")

    %{
      who: "marta",
      key: "laptop",
      totals: %{total: total},
      groups: [%{type: :work, urgency: :normal, total: total, items: items}]
    }
  end

  @doc "Three phases, one after another."
  def linear do
    workflow("Purchase orders", [
      phase("Request", %{person: "ana"}, "What to buy and why", %{next: "Order"}),
      phase("Order", %{role: "role:buyer"}, "The order sent to the supplier", %{next: "Receive"}),
      phase("Receive", %{agent_of: "pedro"}, "The goods checked against the order", %{})
    ])
  end

  @doc "A yes/no question, a jump, a blocked exit that goes back and a blocked handoff."
  def branched do
    workflow("Offer to a client", [
      phase("Draft", %{agent_of: "pedro"}, "A draft of the offer", %{
        next: "Review",
        expected_time: "P3D"
      }),
      phase("Review", %{role: "role:sales-lead"}, "Is it good to send?", %{
        requires_approval: true,
        branches: [%{answer: "yes", to: "Send"}, %{answer: "no", to: "Rework"}]
      }),
      phase("Rework", %{person: "ana"}, "The offer fixed", %{
        next: "Send",
        blocked_exit: "Review"
      }),
      phase("Send", %{person: "marta"}, "Sent to the client", %{
        next: "Follow up",
        blocked_handoff: %{person: "marta"}
      }),
      phase("Follow up", %{person: "marta"}, "The answer of the client written down", %{})
    ])
  end

  def workflow(name, phases, extra \\ %{}),
    do:
      Map.merge(
        %{
          id: "workflow_1",
          area: "offers",
          name: name,
          version: 2,
          state: :active,
          phases: phases
        },
        extra
      )

  def step(phase, extra),
    do:
      Map.merge(
        %{phase: phase, visit: 1, work_id: "work_#{phase}", duration_seconds: 0},
        extra
      )

  @doc "A running case on its second visit of `Review`, late and with things attached."
  def running_case do
    view = branched()

    %{
      id: "case_1",
      area: "offers",
      version: 2,
      name: "Acme offer",
      state: :open,
      phase: "Review",
      delayed: true,
      waits_for: %{role: "role:sales-lead"},
      diagram: %{name: view.name, phases: view.phases},
      steps: [
        step("Draft", %{
          closed_at: ~U[2026-12-12 10:00:00Z],
          closed_by: "pedro",
          outcome: :done,
          duration_seconds: 172_800,
          assignees: ["pedro"]
        }),
        step("Review", %{
          closed_at: ~U[2026-12-13 10:00:00Z],
          closed_by: "ana",
          outcome: :done,
          branch: "no",
          approved_by: "ana",
          duration_seconds: 7_200
        }),
        step("Rework", %{
          closed_at: ~U[2026-12-14 10:00:00Z],
          closed_by: "ana",
          outcome: :blocked,
          duration_seconds: 600
        }),
        step("Review", %{
          visit: 2,
          state: :in_progress,
          assignees: ["marta"],
          late: true,
          duration_seconds: 90_000
        })
      ],
      attachments: [
        %{type: :document, id: "doc_1", title: "Acme price list.pdf"},
        %{type: :claim, id: "claim_1", title: "Offers are valid for thirty days."},
        %{type: :pointer, id: "pointer_1"}
      ]
    }
  end

  @doc "Thirty phases with long texts, yes/no questions that jump ahead and exits that go back."
  def long do
    closes = String.duplicate("Everything the client asked for, checked and written down. ", 30)

    phases =
      for i <- 1..30 do
        extra =
          cond do
            i == 30 ->
              %{}

            rem(i, 3) == 0 and i < 27 ->
              %{
                branches: [
                  %{answer: "yes", to: "Phase #{i + 1}"},
                  %{answer: "no", to: "Phase #{i + 4}"}
                ]
              }

            true ->
              %{next: "Phase #{i + 1}"}
          end

        extra =
          if rem(i, 4) == 0, do: Map.put(extra, :blocked_exit, "Phase #{i - 3}"), else: extra

        phase("Phase #{i}", %{role: "role:buyer"}, closes, extra)
      end

    workflow("A very long workflow", phases)
  end

  @doc "The largest case: the long workflow, every phase reached ten times and a hundred things attached."
  def long_case do
    view = long()

    steps =
      for visit <- 1..10, phase <- view.phases do
        step(phase.name, %{
          visit: visit,
          closed_at: ~U[2026-12-12 10:00:00Z],
          closed_by: "pedro",
          outcome: :done,
          duration_seconds: 3_600
        })
      end

    %{
      running_case()
      | phase: "Phase 30",
        diagram: %{name: view.name, phases: view.phases},
        steps: steps,
        attachments:
          for(
            i <- 1..100,
            do: %{type: :claim, id: "claim_#{i}", title: String.duplicate("A long title. ", 40)}
          )
    }
  end
end
