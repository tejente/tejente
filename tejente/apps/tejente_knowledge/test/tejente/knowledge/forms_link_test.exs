defmodule Tejente.Knowledge.FormsLinkTest do
  @moduledoc "FM59-FM72 (SPRINT-168, ADR-153): the open links of a form, for who has no account."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.FormCasesWorld, only: [form!: 2, form!: 4, workflow!: 3]
  import Tejente.Knowledge.Test.FormsWorld

  alias Tejente.Knowledge.Cases.Application.Get, as: CaseGet

  alias Tejente.Knowledge.Forms.Application.{
    Archive,
    Get,
    GetSubmission,
    LinkCreate,
    LinkRevoke,
    LinkUpdate,
    Mark,
    OpenByLink,
    Pause,
    Publish,
    Spam,
    Submissions,
    SubmitByLink,
    Update
  }

  alias Tejente.Knowledge.Test.FormCasesWorld
  alias Tejente.Knowledge.Test.InMemory.{Clock, Env, OMap}
  alias Tejente.Knowledge.Work.Application.Get, as: WorkGet

  setup do
    w = world()
    %{w: w, form: published!(w)}
  end

  defp link!(w, form, extra \\ %{}) do
    cmd = Map.merge(%{request_id: req(), id: form, name: "Website"}, extra)
    {:ok, %{link_id: id, token: token}} = LinkCreate.run(w.d, "boss", cmd)
    {id, token.()}
  end

  defp nonce, do: 16 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

  defp send_by(w, token, extra \\ %{}, opts \\ %{}) do
    input =
      Map.merge(
        %{token: token, request_id: nonce(), version: 1, data: %{"name" => "Zyxanon"}},
        extra
      )

    SubmitByLink.run(w.d, input, opts)
  end

  defp code({:error, %{code: code}}), do: code
  defp code({:ok, _}), do: :ok

  defp open(w, token, extra \\ %{}), do: OpenByLink.run(w.d, Map.put(extra, :token, token))
  defp revoke(w, actor, id), do: LinkRevoke.run(w.d, actor, %{request_id: req(), id: id})
  defp db(w), do: Env.db(w.d.scope)
  defp notices(w), do: Enum.map(db(w).outbox, & &1.summary)

  defp links(w, actor, form) do
    {:ok, view} = Get.run(w.d, actor, %{id: form})
    view[:links]
  end

  test "FM59 only who decides creates a link, of a published form, with a name and an optional end",
       %{w: w, form: form} do
    cmd = fn extra -> Map.merge(%{request_id: req(), id: form, name: "Website"}, extra) end

    assert code(LinkCreate.run(w.d, "writer", cmd.(%{}))) == :forbidden
    assert code(LinkCreate.run(w.d, "reader", cmd.(%{}))) == :forbidden
    assert code(LinkCreate.run(w.d, "outsider", cmd.(%{}))) == :not_found
    assert code(LinkCreate.run(w.d, "boss", cmd.(%{name: "  "}))) == :invalid_input

    assert code(LinkCreate.run(w.d, "boss", cmd.(%{name: String.duplicate("a", 101)}))) ==
             :invalid_input

    assert code(LinkCreate.run(w.d, "boss", cmd.(%{daily_limit: 0}))) == :invalid_input
    assert code(LinkCreate.run(w.d, "boss", cmd.(%{daily_limit: 1001}))) == :invalid_input
    assert code(LinkCreate.run(w.d, "boss", cmd.(%{ends_at: at()}))) == :invalid_input

    draft = draft!(w, %{area: "open"})

    assert code(LinkCreate.run(w.d, "boss", %{request_id: req(), id: draft, name: "x"})) ==
             :form_not_open

    ends = DateTime.add(at(), 3600)
    assert {:ok, %{link_id: id}} = LinkCreate.run(w.d, "boss", cmd.(%{ends_at: ends}))

    assert [%{id: ^id, name: "Website", state: :active, daily_limit: 100, ends_at: ^ends}] =
             links(w, "boss", form)

    # who sees the area and does not decide reads no link
    assert links(w, "writer", form) == nil
  end

  test "FM59 a form keeps at most 10 links alive: a revoked or ended one makes room", %{
    w: w,
    form: form
  } do
    ids = for _ <- 1..9, do: elem(link!(w, form), 0)
    _ = link!(w, form, %{ends_at: DateTime.add(at(), 60)})
    cmd = fn -> %{request_id: req(), id: form, name: "One more"} end
    assert code(LinkCreate.run(w.d, "boss", cmd.())) == :limit_reached

    assert code(revoke(w, "writer", hd(ids))) == :forbidden
    assert {:ok, %{state: :revoked}} = revoke(w, "boss", hd(ids))
    assert code(revoke(w, "boss", hd(ids))) == :invalid_transition
    assert {:ok, _} = LinkCreate.run(w.d, "boss", cmd.())
    assert code(LinkCreate.run(w.d, "boss", cmd.())) == :limit_reached

    Clock.advance_days(w.env, 1)
    assert {:ok, _} = LinkCreate.run(w.d, "boss", cmd.())
  end

  test "FM60 the token is random, only its hash is stored, and it is shown once", %{
    w: w,
    form: form
  } do
    cmd = %{request_id: "req-link", id: form, name: "Website"}
    assert {:ok, %{link_id: id, token: token}} = LinkCreate.run(w.d, "boss", cmd)
    token = token.()
    assert byte_size(token) == 43
    assert {:ok, again} = LinkCreate.run(w.d, "boss", cmd)
    assert again == %{link_id: id, form_id: form, shown_before: true}

    refute inspect(db(w), limit: :infinity, printable_limit: :infinity) =~ token
    refute inspect(links(w, "boss", form)) =~ token

    assert db(w).form_links |> OMap.values() |> hd() |> Map.get(:token_hash) ==
             :crypto.hash(:sha256, token)

    {_, other} = link!(w, form)
    refute other == token
  end

  test "FM61 who holds a link sends one submission with no member, and nothing says who", %{w: w} do
    wf = workflow!(w, "open", FormCasesWorld.phases())
    form = form!(w, wf, %{completes_first_phase: false, name_field: "when"}, "open")
    {link, token} = link!(w, form, %{name: "Shop window"})

    assert {:ok, result} =
             send_by(w, token, %{data: %{"name" => "Zyxanon", "when" => "2027-01-02"}})

    assert Map.keys(result) == [:submission_id]

    sent = w.d.forms.get_submission(w.d.scope, result.submission_id)
    assert %{origin: :link, submitted_by: nil, link_id: ^link, link_name: "Shop window"} = sent
    assert sent.case_id

    c = w.d.cases.get(w.d.scope, sent.case_id)
    assert c.author == "system"
    # the name takes no value of a field from who has no account
    refute c.name =~ "2027-01-02"

    refute inspect(db(w).events, limit: :infinity, printable_limit: :infinity) =~ "Zyxanon"
    assert [%{actor: ^link}] = Enum.filter(db(w).events, &(&1.type == "FormSubmitted"))
  end

  test "FM61 the token is the authority of the public page and of no other use case", %{
    w: w,
    form: form
  } do
    {link, token} = link!(w, form)

    for who <- [token, link, "system"] do
      assert code(Submissions.run(w.d, who, %{id: form})) != :ok
      assert code(Get.run(w.d, who, %{id: form})) != :ok
      assert code(revoke(w, who, link)) != :ok

      assert code(
               Tejente.Knowledge.Forms.Application.Submit.run(w.d, who, %{
                 request_id: req(),
                 id: form,
                 data: %{"name" => "x"}
               })
             ) != :ok
    end
  end

  test "FM62 a link works whatever the visibility of the form", %{w: w, form: form} do
    {_, token} = link!(w, form)

    for visibility <- [:hidden, :inherit, :listed] do
      {:ok, _} = Update.run(w.d, "boss", %{request_id: req(), id: form, visibility: visibility})
      assert {:ok, %{name: "Holidays"}} = open(w, token)
      assert {:ok, _} = send_by(w, token)
    end
  end

  test "FM63 every link that does not work is refused alike, also dying between open and send", %{
    w: w,
    form: form
  } do
    {revoked, revoked_token} = link!(w, form)
    {:ok, _} = revoke(w, "boss", revoked)
    {_, ended_token} = link!(w, form, %{ends_at: DateTime.add(at(), 60)})
    {_, token} = link!(w, form)
    assert {:ok, _} = open(w, token)
    Clock.advance_days(w.env, 1)

    gone = {:error, Tejente.Knowledge.Forms.Application.ByLink.gone()}
    unknown = String.duplicate("a", 43)

    for bad <- [revoked_token, ended_token, unknown, "", "short", <<255, 254>>, nil, 7] do
      assert open(w, bad) == gone
      assert send_by(w, bad) == gone
    end

    {:ok, _} = Pause.run(w.d, "boss", %{request_id: req(), id: form})
    assert open(w, token) == gone
    assert send_by(w, token) == gone
    {:ok, _} = publish(w, "boss", form)
    assert {:ok, _} = open(w, token)

    for status <- [:suspended, :deleted] do
      Env.update_net(w.d.scope, &%{&1 | status: status})
      assert open(w, token) == gone
      assert send_by(w, token) == gone
      Env.update_net(w.d.scope, &%{&1 | status: :active})
    end

    Env.update_net(w.d.scope, fn net -> put_in(net.areas["hr"].status, :retiring) end)
    assert open(w, token) == gone
    assert send_by(w, token) == gone
    Env.update_net(w.d.scope, fn net -> put_in(net.areas["hr"].status, :active) end)

    {:ok, _} = Archive.run(w.d, "boss", %{request_id: req(), id: form})
    assert open(w, token) == gone
  end

  test "FM64 the public page reads the published fields and texts, and nothing else", %{w: w} do
    form = published!(w, %{area: "open", description: "About", privacy: "We keep it."})
    {_, token} = link!(w, form)
    {:ok, _} = send_by(w, token)

    assert {:ok, view} = open(w, token)

    assert Map.keys(view) |> Enum.sort() ==
             [:description, :fields, :name, :privacy, :version]

    refute inspect(view) =~ "open"
    refute inspect(view) =~ form
    refute inspect(view) =~ "Zyxanon"
  end

  test "FM65 a link takes its limit a day, each notice goes once, and members are counted apart",
       %{w: w, form: form} do
    {_, token} = link!(w, form, %{daily_limit: 5})
    {_, other} = link!(w, form)

    for _ <- 1..3, do: assert({:ok, _} = send_by(w, token))
    assert notices(w) == []
    assert {:ok, _} = send_by(w, token)
    assert [near] = notices(w)
    assert near =~ "80 %" and near =~ "Website"
    assert {:ok, _} = send_by(w, token)
    assert length(notices(w)) == 2
    assert code(send_by(w, token)) == :daily_limit_reached
    assert {:ok, %{full_until: ~U[2026-12-31 00:00:00Z]}} = open(w, token)
    assert length(notices(w)) == 2

    # another link and the members are not touched
    assert {:ok, _} = send_by(w, other)
    assert {:ok, _} = submit(w, "outsider", form)
    assert w.d.forms.day(w.d.scope, form, ~D[2026-12-30]).sent == 1

    Clock.advance_days(w.env, 1)
    assert {:ok, _} = send_by(w, token)
  end

  test "FM65 open submissions do not spend the daily limit of the members", %{w: w, form: form} do
    {:ok, _} = Update.run(w.d, "boss", %{request_id: req(), id: form, daily_limit: 1})
    {_, token} = link!(w, form)
    for _ <- 1..3, do: assert({:ok, _} = send_by(w, token))
    assert {:ok, _} = submit(w, "outsider", form)
    assert code(submit(w, "outsider", form)) == :daily_limit_reached
    assert {:ok, _} = send_by(w, token)
  end

  defp limit(w, actor, link, value, extra \\ %{}) do
    cmd = Map.merge(%{request_id: req(), id: link, daily_limit: value}, extra)
    LinkUpdate.run(w.d, actor, cmd)
  end

  test "FM78 who decides changes the daily limit of a link: the count of the day stays", %{
    w: w,
    form: form
  } do
    {link, token} = link!(w, form, %{daily_limit: 1})
    assert {:ok, _} = send_by(w, token)
    assert code(send_by(w, token)) == :daily_limit_reached
    assert [full] = notices(w)

    assert {:ok, %{link_id: ^link, form_id: ^form, daily_limit: 3}} = limit(w, "boss", link, 3)
    assert {:ok, %{links: [%{daily_limit: 3, sent_today: 1}]}} = Get.run(w.d, "boss", %{id: form})

    # open again the same day, and neither notice goes twice in a day
    assert {:ok, _} = send_by(w, token)
    assert {:ok, _} = send_by(w, token)
    assert code(send_by(w, token)) == :daily_limit_reached
    assert notices(w) == [full]

    # lowered under what already came in: full
    assert {:ok, _} = limit(w, "boss", link, 2)
    assert code(send_by(w, token)) == :daily_limit_reached
  end

  test "FM78 a limit raised after the warning tells once that the link is full", %{
    w: w,
    form: form
  } do
    {link, token} = link!(w, form, %{daily_limit: 5})
    for _ <- 1..4, do: assert({:ok, _} = send_by(w, token))
    assert [near] = notices(w)
    assert near =~ "80 %"

    {:ok, _} = limit(w, "boss", link, 6)
    for _ <- 1..2, do: assert({:ok, _} = send_by(w, token))
    assert [^near, full] = notices(w)
    assert full =~ "is full"
  end

  test "FM78 only who decides changes it, from 1 to 1,000, on a living link", %{
    w: w,
    form: form
  } do
    {link, _} = link!(w, form)

    for who <- ["writer", "reader"], do: assert(code(limit(w, who, link, 5)) == :forbidden)
    assert code(limit(w, "outsider", link, 5)) == :not_found
    assert code(limit(w, "boss", "formlink_nope", 5)) == :not_found

    for bad <- [0, 1001, nil, "5", 1.5],
        do: assert(code(limit(w, "boss", link, bad)) == :invalid_input)

    request = %{request_id: req()}
    assert {:ok, first} = limit(w, "boss", link, 7, request)
    assert {:ok, ^first} = limit(w, "boss", link, 9, request)
    assert {:ok, %{links: [%{daily_limit: 7}]}} = Get.run(w.d, "boss", %{id: form})

    Env.update_net(w.d.scope, fn net -> put_in(net.areas["hr"].status, :retiring) end)
    assert code(limit(w, "boss", link, 8)) == :area_retiring
    Env.update_net(w.d.scope, fn net -> put_in(net.areas["hr"].status, :active) end)

    {ended, _} = link!(w, form, %{ends_at: DateTime.add(at(), 3600)})
    {:ok, _} = revoke(w, "boss", link)
    assert code(limit(w, "boss", link, 8)) == :invalid_transition
    Clock.advance_days(w.env, 1)
    assert code(limit(w, "boss", ended, 8)) == :invalid_transition
  end

  test "FM66 the address gate is asked only before storing something new", %{w: w, form: form} do
    {_, token} = link!(w, form)
    refuse = %{admit: fn -> false end}
    nonce = nonce()
    assert code(send_by(w, token, %{}, refuse)) == :rate_limited
    assert {:ok, first} = send_by(w, token, %{request_id: nonce})
    assert {:ok, ^first} = send_by(w, token, %{request_id: nonce}, refuse)
    assert code(send_by(w, token, %{data: %{}}, %{admit: fn -> flunk("asked") end})) != :ok
  end

  test "FM67 a repeated send is one submission; a reused id gives nobody another's reference", %{
    w: w,
    form: form
  } do
    {link, token} = link!(w, form)
    {_, other} = link!(w, form)
    nonce = nonce()

    assert {:ok, %{submission_id: first}} = send_by(w, token, %{request_id: nonce})
    assert {:ok, %{submission_id: ^first}} = send_by(w, token, %{request_id: nonce})

    reused = send_by(w, token, %{request_id: nonce, data: %{"name" => "Somebody else"}})
    assert code(reused) == :request_reused
    refute inspect(reused) =~ first

    assert {:ok, %{submission_id: second}} = send_by(w, other, %{request_id: nonce})
    refute second == first
    assert code(send_by(w, token, %{request_id: "short"})) == :invalid_input

    refute inspect(db(w).idempotency, limit: :infinity) =~ nonce
    assert Enum.count(db(w).form_submissions |> OMap.values(), &(&1.link_id == link)) == 1
  end

  test "FM2 FM10 FM68 what does not fit, what is forbidden and another version are refused", %{
    w: w,
    form: form
  } do
    {_, token} = link!(w, form)
    assert code(send_by(w, token, %{data: %{}})) == :invalid_input

    assert {:error, %{code: :forbidden_data, details: %{field: "name"}}} =
             send_by(w, token, %{data: %{"name" => "12345678Z"}})

    {:ok, _} =
      Update.run(w.d, "boss", %{
        request_id: req(),
        id: form,
        fields: [%{key: "name", label: "Your name", type: :short_text, required: true}]
      })

    {:ok, _} = Publish.run(w.d, "boss", %{request_id: req(), id: form})
    assert code(send_by(w, token, %{version: 1})) == :form_changed
    assert {:ok, %{version: 2, seen_fields: [_, _]}} = open(w, token, %{seen: 1})
    assert {:ok, view} = open(w, token, %{seen: 3})
    refute Map.has_key?(view, :seen_fields)
    assert {:ok, _} = send_by(w, token, %{version: 2})
  end

  defmodule NoLock do
    @moduledoc false
    def in_area(_scope, _area, _work), do: raise("the area lock was taken")
  end

  test "FM10 forbidden data is refused before the lock of the area", %{w: w, form: form} do
    {_, token} = link!(w, form)
    w = %{w | d: %{w.d | uow: NoLock}}

    assert {:error, %{code: :forbidden_data, details: %{field: "name"}}} =
             send_by(w, token, %{data: %{"name" => "12345678Z"}})
  end

  test "FM71 the origin goes first in the submission, the case and the work", %{w: w} do
    wf = workflow!(w, "hr", FormCasesWorld.phases())
    {:ok, _} = Archive.run(w.d, "boss", %{request_id: req(), id: hd(forms(w))})
    form = form!(w, wf)
    {link, token} = link!(w, form, %{name: "Fair stand"})
    {:ok, %{submission_id: sid}} = send_by(w, token)
    note = "Received by an open form, not identified: Fair stand"

    assert {:ok, %{origin: :link, origin_note: ^note, link_id: ^link} = seen} =
             GetSubmission.run(w.d, "boss", %{id: sid})

    refute Map.has_key?(seen, :submitted_by)

    case_id = w.d.forms.get_submission(w.d.scope, sid).case_id
    work_id = hd(w.d.cases.get(w.d.scope, case_id).steps).work_id

    unnamed = "Received by an open form, not identified"

    # who reads the submission (who decides, who has its open work) is told by which link (FM71)
    for actor <- ["boss", "writer"] do
      assert {:ok, %{form: %{origin_note: ^note, link_name: "Fair stand"}}} =
               CaseGet.run(w.d, actor, %{id: case_id})

      assert {:ok, %{form: %{origin_note: ^note}}} = WorkGet.run(w.d, actor, %{id: work_id})
    end

    # anybody else who sees the case is told that nobody was identified, and no more
    for seen <- [
          CaseGet.run(w.d, "reader", %{id: case_id}),
          WorkGet.run(w.d, "reader", %{id: work_id})
        ] do
      assert {:ok, %{form: %{came_by_form: true, origin_note: ^unnamed} = form}} = seen
      refute Map.has_key?(form, :link_name)
      refute inspect(seen) =~ "Fair stand"
    end
  end

  defp forms(w), do: w.d.forms.list(w.d.scope, %{areas: ["hr"]}) |> Enum.map(& &1.id)

  test "FM72 the bag filters by link, and spam by link and dates marks only what was listed", %{
    w: w,
    form: form
  } do
    {link, token} = link!(w, form)
    {_, other} = link!(w, form)
    member = sent!(w, form)
    {:ok, %{submission_id: theirs}} = send_by(w, other)
    {:ok, %{submission_id: first}} = send_by(w, token)
    Clock.advance_days(w.env, 2)
    {:ok, %{submission_id: later}} = send_by(w, token)

    bag = fn cmd ->
      {:ok, %{submissions: s}} = Submissions.run(w.d, "boss", Map.put(cmd, :id, form))
      Enum.map(s, & &1.id)
    end

    assert bag.(%{link: link}) == [later, first]

    spam = fn cmd -> Spam.run(w.d, "boss", Map.put(cmd, :request_id, req())) end
    assert code(spam.(%{link: link, confirm: true})) == :invalid_input
    assert code(Spam.run(w.d, "writer", %{request_id: req(), link: link})) == :forbidden
    assert code(Spam.run(w.d, "outsider", %{request_id: req(), link: link})) == :not_found

    assert {:ok, %{preview: true, submissions: [%{submission_id: ^first}]}} =
             spam.(%{link: link, until: at()})

    assert {:ok, %{preview: true, submissions: listed}} = spam.(%{link: link})
    assert Enum.map(listed, & &1.submission_id) == [later, first]

    # what arrives after the list is left out
    {:ok, %{submission_id: after_list}} = send_by(w, token)
    ids = Enum.map(listed, & &1.submission_id)
    assert {:ok, _} = spam.(%{ids: ids, confirm: true})

    states =
      for id <- [first, later, after_list, theirs, member],
          do: w.d.forms.get_submission(w.d.scope, id).state

    assert states == [:spam, :spam, :received, :received, :received]
  end

  test "FM59 a mark of a link submission is as of any other", %{w: w, form: form} do
    {_, token} = link!(w, form)
    {:ok, %{submission_id: sid}} = send_by(w, token)

    assert {:ok, %{state: :processed}} =
             Mark.run(w.d, "boss", %{request_id: req(), id: sid, mark: :process})
  end
end
