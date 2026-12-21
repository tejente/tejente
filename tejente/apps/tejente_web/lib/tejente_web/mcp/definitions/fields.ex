defmodule TejenteWeb.Mcp.Definitions.Fields do
  @moduledoc "The field helpers the input schemas of the tools are written with."

  # `required` travels inside `anyOf` (ADR-049): the client validates it, and phantom_mcp — which reads
  # only a plain `required` — leaves the message to us, so the error can say how to send the field.
  def obj(properties, required \\ []) do
    schema = %{type: "object", properties: properties, additionalProperties: false}
    if required == [], do: schema, else: Map.put(schema, :anyOf, [%{required: required}])
  end

  def str(extra \\ %{}), do: Map.merge(%{type: "string", minLength: 1, maxLength: 200}, extra)
  def text(max), do: %{type: "string", minLength: 1, maxLength: max}
  def date, do: %{type: "string", format: "date-time"}
  def bool, do: %{type: "boolean"}

  def int(min, max, extra \\ %{}),
    do: Map.merge(%{type: "integer", minimum: min, maximum: max}, extra)

  # The allowed values travel inside `anyOf`, for the same reason as `required`: phantom_mcp reads only
  # a plain `enum`, so the message with the allowed values and the way out is ours (ADR-049).
  def enum(values), do: %{type: "string", anyOf: [%{enum: values}]}
  def list(item, max), do: %{type: "array", items: item, maxItems: max}
  def id, do: str()
  def ids(max \\ 50), do: list(id(), max)
  def tags, do: list(str(%{maxLength: 50}), 20)
  def scope, do: obj(%{country: %{type: "string"}, language: %{type: "string"}})
  def visibility, do: %{type: "string", pattern: "^(public|internal|role:[a-z0-9][a-z0-9-]*)$"}

  def claim_types, do: ~w(fact rule decision definition procedure pointer)

  def request_id,
    do: %{
      type: "string",
      minLength: 8,
      maxLength: 200,
      description:
        "A new unique value (e.g. a UUID) per intended action. Send the same one to retry."
    }

  def file,
    do:
      obj(
        %{
          name: str(),
          mediaType: str(),
          content: %{type: "string", description: "Base64 of the file."}
        },
        ["name", "mediaType", "content"]
      )

  def diagram_action,
    do:
      Map.put(
        enum(~w(diagram)),
        :description,
        "diagram: answer a picture (PNG) and a url that draws it again for 5 minutes."
      )

  def diagram_language,
    do:
      Map.put(
        enum(~w(en es)),
        :description,
        "diagram only: the language of the labels. Default en; what people wrote is not translated."
      )
end
