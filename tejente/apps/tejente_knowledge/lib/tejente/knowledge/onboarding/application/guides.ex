defmodule Tejente.Knowledge.Onboarding.Application.Guides do
  @moduledoc """
  OG10: the two guides, files of the release pinned byte for byte by their fixtures. They carry no text of any
  network. `:administrator` and `:member`.
  """
  @dir Path.join(__DIR__, "guides")
  @roles [:administrator, :member]

  @texts Map.new(@roles, fn role ->
           path = Path.join(@dir, "#{role}.md")
           @external_resource path
           {role, File.read!(path)}
         end)

  def roles, do: @roles
  def text(role), do: Map.fetch!(@texts, role)
end
