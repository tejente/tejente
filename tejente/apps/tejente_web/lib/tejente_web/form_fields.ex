defmodule TejenteWeb.FormFields do
  @moduledoc """
  One field of a form, drawn by its type (FM27), with its help and its error tied to the control. It takes
  only the field and what was typed, so a page with no session draws it the same (SPRINT-168).

  The control is named `form_data[<key>]`: a key that holds `data` is filtered from the logs (FM32).
  """
  use Phoenix.Component
  use Gettext, backend: TejenteWeb.Gettext

  attr :field, :map, required: true, doc: "as a use case of forms gives it"
  attr :value, :string, default: nil, doc: "what was typed"
  attr :error, :string, default: nil

  def input(assigns) do
    %{field: field, error: error} = assigns
    id = dom_id(field.key)

    described =
      [field[:help] && id <> "-help", error && id <> "-error"]
      |> Enum.filter(&is_binary/1)
      |> Enum.join(" ")

    assigns =
      assign(assigns,
        id: id,
        name: "form_data[#{field.key}]",
        control: %{
          "aria-invalid": error && "true",
          "aria-describedby": if(described != "", do: described),
          required: field.required
        }
      )

    ~H"""
    <div class="cj-field cj-form-field">
      <label for={@id}>
        {@field.label}
        <span :if={@field.required} class="cj-required">({gettext("required")})</span>
      </label>
      <p :if={@field[:help]} id={@id <> "-help"} class="cj-hint cj-form-text">
        <span class="cj-form-lines">{@field.help}</span>
      </p>
      <.control
        type={@field.type}
        id={@id}
        name={@name}
        value={@value}
        options={choices(@field)}
        rest={@control}
      />
      <div :if={@error} id={@id <> "-error"} class="cj-notice cj-error" role="alert">
        ! {@error}
      </div>
    </div>
    """
  end

  @doc "The id of the control of a field."
  def dom_id(key), do: "field-" <> key

  @doc "What the page says beside a field that is wrong."
  def message(%{}, :required), do: gettext("This field is required.")
  def message(%{type: :number}, _), do: gettext("Write a number, with no thousands separator.")
  def message(%{type: :date}, _), do: gettext("Write a date.")
  def message(%{type: :yes_no}, _), do: gettext("Choose yes or no.")
  def message(%{type: :option}, _), do: gettext("Choose one of the options.")
  def message(%{type: :email}, _), do: gettext("Write an e-mail address, up to 254 characters.")
  def message(%{type: :phone}, _), do: gettext("Write a phone number.")
  def message(%{type: :short_text}, _), do: gettext("Write at most 200 characters.")
  def message(%{type: :long_text}, _), do: gettext("Write at most 5,000 characters.")

  defp choices(%{type: :yes_no}), do: [{"true", gettext("Yes")}, {"false", gettext("No")}]
  defp choices(%{type: :option, options: options}), do: Enum.map(options, &{&1, &1})
  defp choices(_field), do: []

  attr :type, :atom, required: true
  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :value, :string, required: true
  attr :options, :list, required: true
  attr :rest, :map, required: true

  defp control(%{type: :long_text} = assigns) do
    ~H"""
    <textarea id={@id} name={@name} rows="6" {@rest}>{Phoenix.HTML.Form.normalize_value("textarea", @value)}</textarea>
    """
  end

  defp control(%{type: type} = assigns) when type in [:yes_no, :option] do
    ~H"""
    <select id={@id} name={@name} {@rest}>
      <option value="">{gettext("Choose…")}</option>
      <option :for={{value, label} <- @options} value={value} selected={value == @value}>
        {label}
      </option>
    </select>
    """
  end

  defp control(assigns) do
    ~H"""
    <input
      id={@id}
      name={@name}
      type={input_type(@type)}
      inputmode={@type == :number && "decimal"}
      value={@value}
      {@rest}
    />
    """
  end

  defp input_type(:date), do: "date"
  defp input_type(:email), do: "email"
  defp input_type(:phone), do: "tel"
  defp input_type(_), do: "text"
end
