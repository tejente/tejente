defmodule TejenteWeb.AreaLive do
  @moduledoc """
  The area editor of the admin hub (AR2..AR7, AH5; designs `EditarArea`, `NuevaArea`): one page to create an
  area or sub-area (`/n/:network/admin/areas/new`) and one to edit it (`/n/:network/admin/areas/:area`):
  description, sub-areas, the responsible role and the second responsible chosen **from the catalog** (with a
  warning when nobody holds the role, which never stops saving), how it is written, the rules (expiry, who sees
  it, forbidden data), delegations, a preview «Así queda», and the two-phase retirement. The id is the name of
  the area and never changes. Rules (slugs, reserved ids, depth) come from `AreaTree` and the policy is
  validated by the core's own parser; this screen only shows what the use cases answer.
  """
  use TejenteWeb, :live_view

  alias Tejente.Networks.Memberships.Application.ListMembers
  alias Tejente.Networks.Networks.Application.LoadNetworkConfig
  alias Tejente.Networks.Roles.Application.ListRoles
  alias TejenteWeb.{AreaView, Cajetin, NetworkOptions, RoleErrors, RolesAdmin}

  alias Tejente.Networks.Settings.Application.{
    CreateArea,
    GetNetworkSettings,
    RequestAreaRetirement,
    UpdateArea
  }

  @impl true
  def mount(params, _session, socket) do
    socket = assign(socket, info: nil, error: nil, retiring: nil, page_title: gettext("Area"))

    case params["area"] do
      nil -> {:ok, socket |> assign(mode: :new, area_id: nil) |> load(params["parent"])}
      id -> existing(socket, id)
    end
  end

  defp existing(socket, id) do
    socket = assign(socket, mode: :edit, area_id: id)

    if area(socket, id) do
      {:ok, load(socket, nil)}
    else
      {:ok,
       socket
       |> put_flash(:error, gettext("We could not find that area."))
       |> push_navigate(to: "/n/#{socket.assigns.network}/admin?tab=areas")}
    end
  end

  # An area is read from the configuration the core uses.
  defp area(socket, id) do
    {:ok, config} = LoadNetworkConfig.run(socket.assigns.network)
    Enum.find(config.areas, &(&1["id"] == id))
  end

  defp load(socket, parent) do
    {:ok, config} = LoadNetworkConfig.run(socket.assigns.network)

    {:ok, roles} =
      ListRoles.run(%{base(socket) | actor: RolesAdmin.acting(socket.assigns.current_actor)})

    {:ok, members} = ListMembers.run(base(socket))
    {:ok, settings} = GetNetworkSettings.run(base(socket))

    socket =
      assign(socket,
        areas: config.areas,
        version: config.version,
        role_options: for(r <- roles, r.state == :active, do: r.id),
        members: members
      )

    form =
      case socket.assigns.mode do
        :new -> new_form(settings, parent)
        :edit -> edit_form(Enum.find(config.areas, &(&1["id"] == socket.assigns.area_id)))
      end

    assign(socket, form: Map.merge(form, socket.assigns[:form_edits] || %{}))
  end

  # NS4: what the network proposes for a new area
  defp new_form(settings, parent) do
    %{
      "id" => "",
      "parent" => parent || "",
      "description" => "",
      "owner" => "",
      "steward" => "",
      "level" => NetworkOptions.area_level(settings.default_level),
      "ttl" => NetworkOptions.area_ttl(settings.default_ttl),
      "visibility" => "",
      "forbidden" => "",
      "delegations" => ""
    }
  end

  defp edit_form(nil), do: %{}

  defp edit_form(area) do
    policy = area["policy"] || %{}

    %{
      "description" => area["description"] || "",
      "owner" => area["owner"] || "",
      "steward" => area["steward"] || "",
      "level" => AreaView.level(area),
      "ttl" => if(is_binary(policy["ttl"]), do: policy["ttl"], else: ""),
      "visibility" => policy["defaultVisibility"] || "",
      "forbidden" => Enum.join(policy["forbiddenData"] || [], "\n"),
      "delegations" => delegations_text(policy)
    }
  end

  defp base(socket), do: %{actor: socket.assigns.current_actor, network: socket.assigns.network}

  @impl true
  def handle_info({:domain_event, _}, socket), do: {:noreply, refresh(socket)}
  def handle_info({:network_changed, _}, socket), do: {:noreply, refresh(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  # What somebody else changed shows up; what this admin is typing is kept.
  defp refresh(%{assigns: %{mode: :new}} = socket), do: socket

  defp refresh(socket) do
    if area(socket, socket.assigns.area_id),
      do: load(assign(socket, form_edits: socket.assigns.form), nil),
      else: push_navigate(socket, to: "/n/#{socket.assigns.network}/admin?tab=areas")
  end

  @impl true
  def handle_event("change", params, socket) do
    f = params["create"] || params["edit"] || %{}
    {:noreply, assign(socket, form: Map.merge(socket.assigns.form, Map.drop(f, ["version"])))}
  end

  def handle_event("create", %{"create" => f}, socket) do
    area =
      %{
        "id" => String.trim(f["id"] || ""),
        "owner" => String.trim(f["owner"] || ""),
        "policy" => %{"level" => f["level"]} |> put_present("ttl", f["ttl"])
      }
      |> put_present("parent", f["parent"])
      |> put_present("steward", blank_to_nil(f["steward"]))
      |> put_present("description", blank_to_nil(f["description"]))

    case CreateArea.run(Map.merge(base(socket), %{area: area})) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Area created."))
         |> push_navigate(to: "/n/#{socket.assigns.network}/admin/areas/#{area["id"]}")}

      {:error, error} ->
        {:noreply, handle_error(socket, error, f)}
    end
  end

  def handle_event("update", %{"edit" => f}, %{assigns: %{mode: :edit}} = socket) do
    id = socket.assigns.area_id
    current = area(socket, id) || %{}

    changes = %{
      "owner" => String.trim(f["owner"] || ""),
      "steward" => blank_to_nil(f["steward"]),
      "description" => blank_to_nil(f["description"]),
      "policy" => policy(current["policy"] || %{}, f)
    }

    case UpdateArea.run(
           Map.merge(base(socket), %{
             area_id: id,
             changes: changes,
             version: String.to_integer(f["version"] || "0")
           })
         ) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(form_edits: nil)
         |> load(nil)
         |> assign(
           info:
             gettext(
               "Changes saved. They apply from now on: claims already published are not touched."
             ),
           error: nil
         )}

      {:error, error} ->
        {:noreply, handle_error(socket, error, f)}
    end
  end

  def handle_event("ask_retire", _params, socket),
    do: {:noreply, assign(socket, retiring: socket.assigns.area_id, error: nil, info: nil)}

  def handle_event("cancel", _params, socket),
    do: {:noreply, assign(socket, retiring: nil, error: nil)}

  def handle_event(
        "retire",
        %{"retire" => %{"confirm" => confirm}},
        %{assigns: %{retiring: id}} = socket
      )
      when is_binary(id) do
    if String.trim(confirm) == id,
      do: request_retirement(socket, id),
      else:
        {:noreply,
         assign(socket, error: gettext("Type “%{word}” to confirm.", word: id), info: nil)}
  end

  def handle_event("retry_retire", _params, socket),
    do: request_retirement(socket, socket.assigns.area_id)

  defp request_retirement(socket, id) do
    case RequestAreaRetirement.run(Map.merge(base(socket), %{area_id: id})) do
      {:ok, _} ->
        {:noreply,
         socket
         |> load(nil)
         |> assign(
           retiring: nil,
           info:
             gettext("We have asked for the retirement: we are checking that the area is empty."),
           error: nil
         )}

      {:error, error} ->
        {:noreply, handle_error(socket, error, nil)}
    end
  end

  defp handle_error(socket, :stale_settings, _f),
    do:
      socket
      |> assign(form_edits: nil)
      |> load(nil)
      |> assign(
        error: gettext("Someone changed the areas while you were editing: we reloaded the page."),
        info: nil
      )

  # what was typed stays on the form
  defp handle_error(socket, error, f) do
    form =
      if is_map(f),
        do: Map.merge(socket.assigns.form, Map.drop(f, ["version"])),
        else: socket.assigns.form

    assign(socket, error: describe(error), info: nil, form: form)
  end

  defp put_present(map, _key, value) when value in [nil, ""], do: map
  defp put_present(map, key, value), do: Map.put(map, key, value)

  defp blank_to_nil(value),
    do: if(String.trim(value || "") == "", do: nil, else: String.trim(value))

  # Keeps every key of the policy the form does not edit (retention, required fields, escalation…).
  defp policy(current, f) do
    current
    |> put_or_drop("level", f["level"])
    |> then(&if(is_map(current["ttl"]), do: &1, else: put_or_drop(&1, "ttl", f["ttl"])))
    |> put_or_drop("defaultVisibility", f["visibility"])
    |> put_or_drop("forbiddenData", lines(f["forbidden"]))
    |> put_or_drop("delegations", delegations(f["delegations"]))
  end

  defp put_or_drop(map, key, value) when value in [nil, "", []], do: Map.delete(map, key)
  defp put_or_drop(map, key, value), do: Map.put(map, key, value)

  defp lines(text),
    do:
      (text || "")
      |> String.split("\n", trim: true)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))

  # `agent:prices = renew, archive` per line
  defp delegations(text) do
    for line <- lines(text), [to, actions] <- [String.split(line, "=", parts: 2)] do
      %{
        "to" => String.trim(to),
        "actions" => actions |> String.split(",", trim: true) |> Enum.map(&String.trim/1)
      }
    end
  end

  defp delegations_text(policy),
    do:
      (policy["delegations"] || [])
      |> Enum.map_join("\n", &"#{&1["to"]} = #{Enum.join(&1["actions"] || [], ", ")}")

  defp describe(:invalid_id),
    do:
      gettext(
        "Use only lowercase letters, numbers and hyphens: for example “ventilated-facades”. It cannot be changed afterwards."
      )

  defp describe(:id_too_long), do: gettext("The name admits at most 200 characters.")

  defp describe(:reserved_id),
    do: gettext("That identifier belonged to a retired area and cannot be reused.")

  defp describe(:duplicate_id), do: gettext("An area with that identifier already exists.")
  defp describe(:parent_not_found), do: gettext("The parent area does not exist.")
  defp describe(:parent_retiring), do: gettext("The parent area is being retired.")
  defp describe(:too_deep), do: gettext("Areas cannot be nested more than 5 levels.")
  defp describe(:invalid_owner), do: gettext("The owner must look like “role:site-manager”.")

  defp describe(:invalid_description),
    do: gettext("The description admits at most 1000 characters.")

  defp describe(:immutable_field),
    do: gettext("The identifier, the parent area and the status cannot be changed.")

  defp describe(:has_children), do: gettext("It has sub-areas: retire them first.")
  defp describe(:retiring), do: gettext("The area is being retired.")
  defp describe(:not_found), do: gettext("The area was not found.")

  defp describe({:invalid_areas, problems}),
    do: gettext("It cannot be saved: %{problems}", problems: Enum.join(problems, "; "))

  defp describe({:forbidden, _}),
    do: gettext("You do not have permission to administer this network.")

  defp describe({:role_not_in_catalog, _} = error), do: RoleErrors.describe(error)
  defp describe(_other), do: gettext("The action could not be completed.")

  # whether somebody holds the role: a role nobody holds leaves the area without people to answer
  defp holders(members, role), do: Enum.count(members, &(role in &1.roles))

  defp orphan?(_members, role) when role in [nil, ""], do: false
  defp orphan?(members, role), do: holders(members, role) == 0

  # the options of a role select: the catalog and, if the area has one outside it, that one too
  defp role_options(options, current) when current in [nil, ""], do: options
  defp role_options(options, current), do: Enum.uniq(options ++ [current])

  defp ttl_label(""), do: gettext("the network’s")

  defp ttl_label(ttl),
    do: Enum.find_value(NetworkOptions.ttl(), ttl, fn {v, l} -> v == ttl && l end)

  defp visibility_label("internal"), do: gettext("any member")
  defp visibility_label("public"), do: gettext("public")
  defp visibility_label(_), do: gettext("the network’s")

  attr :as, :atom, required: true
  attr :form, :map, required: true
  attr :members, :list, required: true
  attr :role_options, :list, required: true
  attr :areas, :list, required: true
  attr :mode, :atom, required: true
  attr :version, :integer, required: true
  attr :read_only, :boolean, default: false
  attr :network, :string, required: true

  defp area_form(assigns) do
    ~H"""
    <.form
      for={%{}}
      as={@as}
      id={if @mode == :new, do: "create-form", else: "edit-form"}
      phx-change="change"
      phx-submit={if @mode == :new, do: "create", else: "update"}
      class="cj-card cj-pad"
      style="display: flex; flex-direction: column; gap: 16px"
    >
      <input :if={@mode == :edit} type="hidden" name={"#{@as}[version]"} value={@version} />

      <h2 class="font-bold">{gettext("What it is")}</h2>
      <Cajetin.field
        :if={@mode == :new}
        id="create_id"
        name="create[id]"
        label={gettext("Name (lowercase letters, numbers and hyphens)")}
        maxlength="200"
        value={@form["id"]}
      />
      <p :if={@mode == :new} class="cj-label">
        {gettext(
          "It is the identifier, of up to 200 characters: claims, links and agents use it, and it cannot be changed."
        )}
      </p>
      <div :if={@mode == :new} class="cj-field">
        <label for="create_parent">{gettext("Parent area")}</label>
        <select id="create_parent" name="create[parent]">
          <option value="">{gettext("— none (first level) —")}</option>
          <option :for={a <- @areas} value={a["id"]} selected={a["id"] == @form["parent"]}>
            {a["id"]}
          </option>
        </select>
      </div>
      <Cajetin.field
        id={"#{@as}_description"}
        name={"#{@as}[description]"}
        label={gettext("Description (what it covers and what it does not)")}
        type="textarea"
        rows="3"
        maxlength="1000"
        value={@form["description"]}
      />

      <h2 class="font-bold">{gettext("Who answers")}</h2>
      <div class="cj-field">
        <label for={"#{@as}_owner"}>{gettext("Responsible role")}</label>
        <select id={"#{@as}_owner"} name={"#{@as}[owner]"}>
          <option value="" selected={@form["owner"] in [nil, ""]}>
            {gettext("— choose a role —")}
          </option>
          <option
            :for={r <- role_options(@role_options, @form["owner"])}
            value={r}
            selected={r == @form["owner"]}
          >
            {r}
          </option>
        </select>
        <div :if={orphan?(@members, @form["owner"])} id="owner-warning" class="cj-notice cj-warn">
          ○ {gettext(
            "Nobody holds the role %{role} yet: the area can be saved, but it will have nobody to ask until someone receives it.",
            role: @form["owner"]
          )}
        </div>
      </div>
      <div class="cj-field">
        <label for={"#{@as}_steward"}>{gettext("Second responsible (optional)")}</label>
        <select id={"#{@as}_steward"} name={"#{@as}[steward]"}>
          <option value="" selected={@form["steward"] in [nil, ""]}>
            {gettext("None")}
          </option>
          <option
            :for={r <- role_options(@role_options, @form["steward"])}
            value={r}
            selected={r == @form["steward"]}
          >
            {r}
          </option>
        </select>
        <span class="cj-label">
          {gettext("It can decide when the owner is away, and receives what is escalated.")}
        </span>
        <div
          :if={orphan?(@members, @form["steward"])}
          id="steward-warning"
          class="cj-notice cj-warn"
        >
          ○ {gettext("Nobody holds the role %{role} yet: it can be saved anyway.",
            role: @form["steward"]
          )}
        </div>
      </div>
      <p class="cj-label">
        <Cajetin.sentence text={gettext("Is a role missing? Create it in %{link}.", link: "%{link}")}>
          <:part name="link">
            <.link navigate={"/n/#{@network}/admin?tab=roles"}>{gettext("Administer · Roles")}</.link>
          </:part>
        </Cajetin.sentence>
      </p>

      <h2 class="font-bold">{gettext("How it is written")}</h2>
      <div class="cj-field">
        <label for={"#{@as}_level"}>{gettext("Write policy")}</label>
        <select id={"#{@as}_level"} name={"#{@as}[level]"}>
          <option
            :for={{value, label} <- NetworkOptions.level()}
            value={value}
            selected={@form["level"] == value}
          >
            {label}
          </option>
        </select>
      </div>

      <h2 class="font-bold">{gettext("Rules")}</h2>
      <div class="cj-field">
        <label for={"#{@as}_ttl"}>{gettext("Claims expire at")}</label>
        <select id={"#{@as}_ttl"} name={"#{@as}[ttl]"}>
          <option value="" selected={@form["ttl"] == ""}>
            {if @mode == :new, do: gettext("No expiry of its own"), else: gettext("The network’s")}
          </option>
          <option
            :for={{value, label} <- NetworkOptions.ttl()}
            :if={value != "never"}
            value={value}
            selected={@form["ttl"] == value}
          >
            {label}
          </option>
        </select>
        <span :if={@mode == :new} class="cj-label">
          <Cajetin.sentence text={
            gettext("The network proposes it; you can change it. (%{link})", link: "%{link}")
          }>
            <:part name="link">
              <.link navigate={"/n/#{@network}/settings/network"}>{gettext("Settings")}</.link>
            </:part>
          </Cajetin.sentence>
        </span>
      </div>
      <div class="cj-field">
        <label for={"#{@as}_visibility"}>{gettext("Who sees it")}</label>
        <select id={"#{@as}_visibility"} name={"#{@as}[visibility]"}>
          <option value="" selected={@form["visibility"] in [nil, ""]}>
            {gettext("The network’s")}
          </option>
          <option value="internal" selected={@form["visibility"] == "internal"}>
            {gettext("Internal (any member)")}
          </option>
          <option value="public" selected={@form["visibility"] == "public"}>
            {gettext("Public")}
          </option>
        </select>
      </div>
      <Cajetin.field
        id={"#{@as}_forbidden"}
        name={"#{@as}[forbidden]"}
        label={gettext("Data that must not appear (one per line)")}
        type="textarea"
        rows="2"
        value={@form["forbidden"]}
      />
      <Cajetin.field
        id={"#{@as}_delegations"}
        name={"#{@as}[delegations]"}
        label={gettext("Delegations (one per line: role:legal = renew)")}
        type="textarea"
        rows="2"
        value={@form["delegations"]}
      />

      <section id="preview" class="cj-card cj-pad" aria-label={gettext("How it looks")}>
        <h2 class="font-bold">{gettext("How it looks")}</h2>
        <p>
          <strong style="overflow-wrap: anywhere">{@form["id"]}</strong> · {answers_text(@form)}
        </p>
        <p>
          {gettext("%{level} · claims expire at: %{ttl} · seen by: %{visibility}",
            level: level_label(NetworkOptions.level(), @form["level"]),
            ttl: ttl_label(@form["ttl"] || ""),
            visibility: visibility_label(@form["visibility"])
          )}
        </p>
      </section>

      <div class="cj-actions">
        <Cajetin.button type="submit" disabled={@read_only}>
          {if @mode == :new, do: gettext("Create area"), else: gettext("Save changes")}
        </Cajetin.button>
        <.link :if={@mode == :new} navigate={"/n/#{@network}/admin?tab=areas"}>
          {gettext("Cancel")}
        </.link>
      </div>
    </.form>
    """
  end

  defp role_name(role) when role in [nil, ""], do: gettext("nobody")
  defp role_name(role), do: Layouts.role_label([role])

  defp answers_text(form) do
    if form["steward"] in [nil, ""],
      do: gettext("answers %{owner}", owner: role_name(form["owner"])),
      else:
        gettext("answers %{owner}, and %{steward} as second",
          owner: role_name(form["owner"]),
          steward: role_name(form["steward"])
        )
  end

  defp level_label(levels, level) do
    Enum.find_value(levels, gettext("Reviewed by whoever answers"), fn {v, l} ->
      v == level && l
    end)
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        current: assigns.area_id && Enum.find(assigns.areas, &(&1["id"] == assigns.area_id)),
        children: AreaView.children(assigns.areas, assigns.area_id)
      )

    ~H"""
    <Layouts.net flash={@flash} active={:admin} {net_assigns(assigns)}>
      <p class="cj-label">
        <.link id="back" navigate={"/n/#{@network}/admin?tab=areas"}>← {gettext("Administer · Areas")}</.link>
      </p>
      <Cajetin.page_header
        title={if @mode == :new, do: gettext("New area"), else: @area_id}
        intro={
          if @mode == :new,
            do: gettext("An area has a name, someone who answers for it and a way of writing in it."),
            else: gettext("What it is, who answers and how it is written.")
        }
      />
      <Cajetin.notice :if={@read_only} kind={:warn}>
        ○ {gettext("The network is suspended: read-only.")}
      </Cajetin.notice>
      <Cajetin.notice :if={@info} kind={:ok}>✓ {@info}</Cajetin.notice>
      <Cajetin.notice :if={@error} kind={:error}>! {@error}</Cajetin.notice>

      <.area_form
        :if={@mode == :new or (@current && @current["status"] != "retiring")}
        as={if @mode == :new, do: :create, else: :edit}
        form={Map.put_new(@form, "id", @area_id)}
        members={@members}
        role_options={@role_options}
        areas={@areas}
        mode={@mode}
        version={@version}
        read_only={@read_only}
        network={@network}
      />

      <section :if={@mode == :edit} id="subareas" class="cj-card cj-pad">
        <h2 class="font-bold">{gettext("Sub-areas")}</h2>
        <ul>
          <li :for={c <- @children}>
            <.link navigate={"/n/#{@network}/admin/areas/#{c["id"]}"}>{c["id"]}</.link>
          </li>
        </ul>
        <p :if={@children == []} class="cj-label">{gettext("None.")}</p>
        <Cajetin.button
          :if={!@read_only}
          id="new-subarea"
          quiet
          navigate={"/n/#{@network}/admin/areas/new?parent=#{@area_id}"}
        >{gettext("+ Sub-area")}</Cajetin.button>
      </section>

      <section
        :if={@current && @current["retirementRejection"] && @current["status"] != "retiring"}
        id="blocked"
        class="cj-card cj-pad"
      >
        <h2 class="font-bold">{gettext("Could not retire “%{id}”", id: @current["id"])}</h2>
        <Cajetin.notice kind={:error}>
          ! {gettext("The area has content. An area is only retired when it is empty.")}
        </Cajetin.notice>
        <ul>
          <li>
            {ngettext(
              "%{count} claim (active, proposed or archived)",
              "%{count} claims (active, proposed or archived)",
              @current["retirementRejection"]["claims"]
            )}
          </li>
          <li>
            {ngettext(
              "%{count} proposal waiting for a decision",
              "%{count} proposals waiting for a decision",
              @current["retirementRejection"]["proposals"]
            )}
          </li>
          <li>
            {ngettext(
              "%{count} unanswered question",
              "%{count} unanswered questions",
              @current["retirementRejection"]["gaps"]
            )}
          </li>
          <li>
            {ngettext(
              "%{count} open dispute",
              "%{count} open disputes",
              @current["retirementRejection"]["disputes"]
            )}
          </li>
          <li>
            {ngettext(
              "%{count} import in progress",
              "%{count} imports in progress",
              @current["retirementRejection"]["imports"]
            )}
          </li>
          <li :if={(@current["retirementRejection"]["documents"] || 0) > 0}>
            {ngettext(
              "%{count} document in custody",
              "%{count} documents in custody",
              @current["retirementRejection"]["documents"]
            )}
          </li>
          <li :if={(@current["retirementRejection"]["submissions"] || 0) > 0}>
            {ngettext(
              "%{count} form submission that still holds its data",
              "%{count} form submissions that still hold their data",
              @current["retirementRejection"]["submissions"]
            )}
          </li>
        </ul>
        <p :if={(@current["retirementRejection"]["submissions"] || 0) > 0}>
          {gettext(
            "Who decides in the area deletes what was sent through its forms, one by one, in the bag of each form."
          )}
        </p>
        <p>
          {gettext(
            "Archive or move that content and try again. Whoever administers does not see the text of the claims: whoever answers does."
          )}
        </p>
      </section>

      <section
        :if={@current && @current["status"] == "retiring"}
        id="retiring"
        class="cj-card cj-pad"
        style="display: flex; flex-direction: column; gap: 12px"
      >
        <h2 class="font-bold">{gettext("Retiring “%{id}”…", id: @current["id"])}</h2>
        <Cajetin.notice kind={:warn}>
          ○ {gettext(
            "We have asked for the retirement. While it is checked, nobody can propose, import or ask in this area."
          )}
        </Cajetin.notice>
        <div>
          <Cajetin.button
            id="retry-retire"
            type="button"
            phx-click="retry_retire"
            disabled={@read_only}
          >
            {gettext("Try again")}
          </Cajetin.button>
        </div>
      </section>

      <section
        :if={@mode == :edit && @current && @current["status"] != "retiring"}
        id="retire"
        class="cj-card cj-pad"
        style="display: flex; flex-direction: column; gap: 12px"
      >
        <h2 class="font-bold">{gettext("Retire the area")}</h2>
        <p class="cj-label">{gettext("Only an empty area can be retired.")}</p>
        <div :if={!@retiring}>
          <Cajetin.button
            id="ask-retire"
            type="button"
            quiet
            phx-click="ask_retire"
            disabled={@read_only}
          >{gettext("Retire this area…")}</Cajetin.button>
        </div>
        <.form
          :if={@retiring}
          for={%{}}
          as={:retire}
          id="retire-form"
          phx-submit="retire"
          style="display: flex; flex-direction: column; gap: 12px"
        >
          <Cajetin.notice kind={:error}>
            ! {gettext(
              "If the area is empty it disappears from the tree and its identifier stays reserved forever: it cannot be created again."
            )}
          </Cajetin.notice>
          <Cajetin.field
            id="retire_confirm"
            name="retire[confirm]"
            label={gettext("Type “%{word}” to confirm", word: @retiring)}
          />
          <div class="cj-actions">
            <Cajetin.button type="submit" danger>{gettext("Ask for the retirement")}</Cajetin.button>
            <Cajetin.button type="button" quiet phx-click="cancel">{gettext("Cancel")}</Cajetin.button>
          </div>
        </.form>
      </section>
    </Layouts.net>
    """
  end
end
