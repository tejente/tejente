defmodule Tejente.Knowledge.Skills.Domain.PackageDiff do
  @moduledoc """
  What changes between the files of two packages (SK36, SK37, SK39, SK41, ADR-136). Pure.

  A file is `%{path, data, link, outside}`. The bytes are not trusted: lines are compared within a budget
  for the whole call, and what is shown of them is cut to a limit and carries no character nobody sees.
  """
  alias Tejente.Knowledge.Shared.Domain.TargetKind
  alias Tejente.Knowledge.Skills.Domain.{HouseRules, LineDiff}

  # characters of lines in one answer, and of one line
  @max_answer 60_000
  @max_line 500
  # a longer file is not compared by lines
  @max_text 2_000_000
  @max_lines 50_000
  # steps of work of one comparison; a text costs a tenth of its bytes before it is split
  @budget 6_000_000
  @context 3

  @scripts ~w(.sh .bash .zsh .fish .py .rb .pl .js .mjs .cjs .ts .ps1 .psm1 .bat .cmd .php .lua .r
              .applescript .scpt .command)
  @script_note "Scripts are told by extension or first line, so the mark may miss some"

  @doc """
  `{:ok, %{files, marks}}` from `before` to `after_`, or `{:error, :unknown_path}`. `opts`: `path`, one file;
  `restricted: true`, names and kind of change only; `marks: :names`, marks that say nothing of the content.
  """
  def compare(before, after_, opts \\ []) do
    changes = changes(before, after_)

    case {opts[:path], select(changes, opts[:path])} do
      {path, []} when path != nil -> {:error, :unknown_path}
      {_path, selected} -> {:ok, result(selected, changes, opts)}
    end
  end

  defp result(selected, changes, opts) do
    files =
      if opts[:restricted],
        do: Enum.map(selected, fn {path, change, _, _} -> %{path: path, change: change} end),
        else: listed(selected, opts[:path] != nil)

    %{files: files, marks: marks(changes, Keyword.get(opts, :marks, :content))}
  end

  defp changes(before, after_) do
    old = Map.new(before, &{&1.path, &1})
    new = Map.new(after_, &{&1.path, &1})

    (Map.keys(old) ++ Map.keys(new))
    |> Enum.uniq()
    |> Enum.sort_by(&{&1 != "SKILL.md", &1})
    |> Enum.flat_map(fn path -> change(path, old[path], new[path]) end)
  end

  defp change(path, nil, new), do: [{path, :added, nil, new}]
  defp change(path, old, nil), do: [{path, :removed, old, nil}]
  defp change(_path, %{data: data, link: link}, %{data: data, link: link}), do: []
  defp change(path, old, new), do: [{path, :changed, old, new}]

  defp select(changes, nil), do: changes
  defp select(changes, path), do: Enum.filter(changes, &(elem(&1, 0) == path))

  # `one?`: the call asked for this file alone, so there is nothing to ask again
  defp listed(changes, one?) do
    {files, _left} =
      Enum.map_reduce(changes, {@budget, @max_answer}, fn {path, change, old, new}, left ->
        entry =
          compact(%{
            path: path,
            change: change,
            size_before: old && byte_size(old.data),
            size_after: new && byte_size(new.data),
            symlink: if((old && old.link) || (new && new.link), do: true)
          })

        {entry, left} = content(entry, old, new, left)
        {explain(entry, one?), left}
      end)

    files
  end

  defp explain(%{cut: why} = entry, one?), do: %{entry | cut: why(why, one?)}
  defp explain(entry, _one?), do: entry

  defp why(:spent, false),
    do: "Lines not compared: too many differences in this answer; ask for it with path"

  defp why(:spent, true),
    do: "Lines not compared: this file alone takes more work than one answer does"

  defp why(:full, false),
    do:
      "Lines cut: the answer reached its limit of #{@max_answer} characters; ask for it with path"

  defp why(:full, true),
    do: "Lines cut: this file alone passes the limit of #{@max_answer} characters"

  defp why(why, _one?), do: why

  defp compact(map), do: Map.reject(map, fn {_k, v} -> is_nil(v) end)

  defp content(entry, old, new, left) do
    a = if old, do: old.data, else: ""
    b = if new, do: new.data, else: ""

    cond do
      not (text?(a) and text?(b)) ->
        sums = %{sha256_before: old && sum(a), sha256_after: new && sum(b)}
        {entry |> Map.put(:binary, true) |> Map.merge(compact(sums)), left}

      why = too_big(a, b) ->
        {cut(entry, "Lines not compared: the file " <> why), left}

      true ->
        {budget, room} = left
        lines(entry, a, b, budget - div(byte_size(a) + byte_size(b), 10), room)
    end
  end

  defp too_big(a, b) do
    cond do
      byte_size(a) > @max_text or byte_size(b) > @max_text -> "is too large"
      # counted before splitting: a list of millions of lines is work too
      too_many_lines?(a, 0) or too_many_lines?(b, 0) -> "has too many lines"
      true -> nil
    end
  end

  defp text?(data), do: String.valid?(data) and :binary.match(data, <<0>>) == :nomatch
  defp sum(data), do: TargetKind.fingerprint(data)
  defp cut(entry, why), do: Map.put(entry, :cut, why)

  defp lines(entry, _a, _b, budget, room) when budget < 0,
    do: {cut(entry, :spent), {budget, room}}

  defp lines(entry, a, b, budget, room) do
    {a_lines, b_lines} = {split(a), split(b)}

    case LineDiff.diff(a_lines, b_lines, budget - length(a_lines) - length(b_lines)) do
      {:ok, ops, left} ->
        crlf? = only_crlf?(a) and only_crlf?(b)
        shown(entry, ops, a_lines, b_lines, crlf?, {left, room})

      {:too_many, left} when left < 0 ->
        {cut(entry, :spent), {left, room}}

      {:too_many, left} ->
        {cut(entry, "Lines not shown: the two texts differ in too many lines"), {left, room}}
    end
  end

  defp too_many_lines?(_text, count) when count > @max_lines, do: true
  defp too_many_lines?(<<?\n, rest::binary>>, count), do: too_many_lines?(rest, count + 1)
  defp too_many_lines?(<<_, rest::binary>>, count), do: too_many_lines?(rest, count)
  defp too_many_lines?(<<>>, _count), do: false

  # whether every line end is CRLF, the only case where the CR says nothing
  defp only_crlf?(text),
    do: length(:binary.matches(text, "\n")) == length(:binary.matches(text, "\r\n"))

  # lines keep their end, so that a change of it is a change
  defp split(text) do
    {last, whole} = text |> :binary.split("\n", [:global]) |> List.pop_at(-1)
    Enum.map(whole, &(&1 <> "\n")) ++ if(last == "", do: [], else: [last])
  end

  defp shown(entry, ops, a, b, crlf?, {budget, room}) do
    counts = Enum.frequencies(ops)

    entry =
      Map.merge(entry, %{added: Map.get(counts, :ins, 0), removed: Map.get(counts, :del, 0)})

    {out, room_left, flags} = take(hunks(ops, a, b), crlf?, room)

    entry =
      if out == [],
        do: entry,
        else: Map.put(entry, :lines, out |> Enum.reverse() |> Enum.join("\n"))

    entry =
      cond do
        :full in flags ->
          cut(entry, :full)

        :long in flags ->
          cut(entry, "Some lines are long and were cut at #{@max_line} characters")

        true ->
          entry
      end

    {entry, {budget, room_left}}
  end

  # the lines that fit, newest first, the room left and why something was cut
  defp take(hunks, crlf?, room) do
    Enum.reduce_while(hunks, {[], room, MapSet.new()}, fn line, {out, room, flags} ->
      {text, long?} = render(line, crlf?)
      # code points, not graphemes: a grapheme has no bound
      cost = points(text) + 1
      flags = if long?, do: MapSet.put(flags, :long), else: flags

      if cost > room,
        do: {:halt, {out, 0, MapSet.put(flags, :full)}},
        else: {:cont, {[text | out], room - cost, flags}}
    end)
  end

  defp points(text), do: length(String.to_charlist(text))

  defp render({:header, text}, _crlf?), do: {text, false}

  defp render({mark, line}, crlf?) do
    {line, ended?} =
      case :binary.last(line) do
        ?\n -> {binary_part(line, 0, byte_size(line) - 1), true}
        _ -> {line, false}
      end

    line = if crlf? and ended?, do: String.trim_trailing(line, "\r"), else: line
    {line, long?} = head(line, @max_line)

    text = mark <> visible(line) <> if(long?, do: " …[line cut]", else: "")
    {if(ended?, do: text, else: text <> "\n\\ No newline at end of file"), long?}
  end

  # the first `n` code points: a grapheme has no bound
  defp head(line, n) do
    case take_points(line, n, 0) do
      size when size == byte_size(line) -> {line, false}
      size -> {binary_part(line, 0, size), true}
    end
  end

  defp take_points(<<char::utf8, rest::binary>>, n, size) when n > 0,
    do: take_points(rest, n - 1, size + byte_size(<<char::utf8>>))

  defp take_points(_rest, _n, size), do: size

  defp visible(line) do
    line = Regex.replace(~r/[\x00-\x08\x0A-\x1F\x7F-\x{9F}]/u, line, &code_point/1)
    Regex.replace(HouseRules.invisible(), line, &code_point/1)
  end

  defp code_point(<<char::utf8>>) do
    "<U+" <> String.pad_leading(Integer.to_string(char, 16), 4, "0") <> ">"
  end

  # the changes with their context, as a stream of lines to render
  defp hunks(ops, a, b) do
    {rows, _, _} =
      Enum.reduce(ops, {[], {a, 0}, {b, 0}}, fn
        :eq, {rows, {[x | a], i}, {[_ | b], j}} ->
          {[{" ", x, i, j} | rows], {a, i + 1}, {b, j + 1}}

        :del, {rows, {[x | a], i}, {b, j}} ->
          {[{"-", x, i, j} | rows], {a, i + 1}, {b, j}}

        :ins, {rows, {a, i}, {[y | b], j}} ->
          {[{"+", y, i, j} | rows], {a, i}, {b, j + 1}}
      end)

    rows = Enum.reverse(rows)

    rows
    |> Enum.with_index()
    |> Enum.reduce([], fn
      {{" ", _, _, _}, _}, ranges -> ranges
      {_, at}, ranges -> widen(ranges, at - @context, at + @context)
    end)
    |> Enum.reverse()
    |> Stream.transform({rows, 0}, fn {from, to}, {rows, at} ->
      rows = Enum.drop(rows, max(from, 0) - at)
      {hunk, rest} = Enum.split(rows, to - max(from, 0) + 1)
      {[header(hunk) | Enum.map(hunk, fn {m, line, _, _} -> {m, line} end)], {rest, to + 1}}
    end)
  end

  defp widen([{from, to} | ranges], next_from, next_to) when next_from <= to + 1,
    do: [{from, next_to} | ranges]

  defp widen(ranges, from, to), do: [{from, to} | ranges]

  defp header([{_, _, i, j} | _] = hunk) do
    old = Enum.count(hunk, &(elem(&1, 0) != "+"))
    new = Enum.count(hunk, &(elem(&1, 0) != "-"))
    {:header, "@@ -#{start(i, old)},#{old} +#{start(j, new)},#{new} @@"}
  end

  defp start(before, 0), do: before
  defp start(before, _count), do: before + 1

  # ── the marks ────────────────────────────────────────────────────────────────────────────────

  defp marks(changes, from) do
    new = for {path, _change, _old, new} <- changes, new, do: {path, new}

    marks = %{
      scripts: for({path, f} <- new, script?(path, from == :content && f.data), do: path),
      outside: for({path, f} <- new, outside?(f, path, from), do: path),
      note: @script_note
    }

    if from == :content, do: Map.put(marks, :invisible, invisible(new)), else: marks
  end

  defp invisible(new), do: for({path, f} <- new, hidden?(f.data), do: path)

  defp script?(path, data) do
    String.downcase(Path.extname(path)) in @scripts or
      match?("#!" <> _, data) or match?("\uFEFF#!" <> _, data)
  end

  defp outside?(file, _path, :content), do: file.outside

  defp outside?(_file, path, :names) do
    String.starts_with?(path, "/") or match?(<<_, ":", _::binary>>, path) or
      ".." in String.split(path, "/")
  end

  defp hidden?(data),
    do: text?(data) and Regex.match?(HouseRules.invisible(), String.trim_leading(data, "\uFEFF"))
end
