# Writes the invented PDFs of the tests next to itself:
#
#     elixir apps/tejente_knowledge/test/fixtures/pdf/make.exs
#
# Every text is made up: no real document belongs in the repository. A page is a list of rows; a row is a
# list of `{x, text}` cells drawn at the same height, so tables and headers are laid out by position.
defmodule MakePdf do
  @pad Base.decode16!("28BF4E5E4E758A4164004E56FFFA01082E2E00B6D0683E802F0CA9FE6453697A")
  @id :crypto.hash(:md5, "tejente-test-pdf")

  # Options: `:user_password` or `:owner_password` encrypt the file (standard handler, revision 2);
  # with only an owner password it opens without one and copying is not allowed. `:title` sets the
  # title of the document.
  def build(pages, opts \\ []) do
    pages = Enum.map(pages, fn rows -> Enum.map(rows, &row/1) end)
    n = length(pages)
    kids = Enum.map_join(1..n, " ", &"#{2 + &1 * 2} 0 R")
    crypt = crypt(opts)

    objects =
      [
        {1, "<< /Type /Catalog /Pages 2 0 R >>", nil},
        {2, "<< /Type /Pages /Kids [#{kids}] /Count #{n} >>", nil},
        {3, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
         nil}
      ] ++
        Enum.flat_map(Enum.with_index(pages, 1), fn {rows, i} ->
          [
            {2 + i * 2,
             "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] " <>
               "/Resources << /Font << /F1 3 0 R >> >> /Contents #{3 + i * 2} 0 R >>", nil},
            {3 + i * 2, nil, content(rows)}
          ]
        end)

    case opts[:title] do
      nil ->
        write(objects, crypt, "")

      title ->
        num = length(objects) + 1
        info = {num, "<< /Title (#{escape(title)}) >>", nil}
        write(objects ++ [info], crypt, "/Info #{num} 0 R ")
    end
  end

  # One page as wide as `chars` letters drawn by a single operator, the stream compressed: a file of
  # under a kilobyte whose text is one huge line.
  def long_line(chars) do
    z = :zlib.open()
    :ok = :zlib.deflateInit(z, 9)
    content = "BT /F1 10 Tf 10 50 Td (" <> String.duplicate("a", chars) <> ") Tj ET"
    data = z |> :zlib.deflate(content, :finish) |> IO.iodata_to_binary()
    :zlib.close(z)

    write(
      [
        {1, "<< /Type /Catalog /Pages 2 0 R >>", nil},
        {2, "<< /Type /Pages /Kids [4 0 R] /Count 1 >>", nil},
        {3, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>", nil},
        {4,
         "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 2000000 100] " <>
           "/Resources << /Font << /F1 3 0 R >> >> /Contents 5 0 R >>", nil},
        {5, "/Filter /FlateDecode", data}
      ],
      nil,
      ""
    )
  end

  defp row(cells) when is_list(cells), do: cells
  defp row(text) when is_binary(text), do: [{60, text}]

  # A blank page keeps its place and draws nothing.
  defp content(rows) do
    rows
    |> Enum.with_index()
    |> Enum.map_join("\n", fn {cells, k} ->
      y = 780 - k * 24

      Enum.map_join(cells, "\n", fn {x, text} ->
        "BT /F1 11 Tf #{x} #{y} Td (#{escape(text)}) Tj ET"
      end)
    end)
  end

  defp escape(text) do
    text
    |> :unicode.characters_to_binary(:utf8, :latin1)
    |> String.replace("\\", "\\\\")
    |> String.replace("(", "\\(")
    |> String.replace(")", "\\)")
  end

  defp write(objects, crypt, trailer) do
    {body, offsets} =
      Enum.reduce(objects, {"%PDF-1.4\n", []}, fn {num, dict, stream}, {acc, offsets} ->
        object =
          case stream do
            nil ->
              "#{num} 0 obj\n#{dict}\nendobj\n"

            data ->
              data = encrypt(crypt, num, data)

              "#{num} 0 obj\n<< #{dict}/Length #{byte_size(data)} >>\nstream\n" <>
                data <> "\nendstream\nendobj\n"
          end

        {acc <> object, offsets ++ [byte_size(acc)]}
      end)

    {extra, body, offsets} =
      case crypt do
        nil ->
          {"", body, offsets}

        %{o: o, u: u, p: p} ->
          num = length(objects) + 1

          object =
            "#{num} 0 obj\n<< /Filter /Standard /V 1 /R 2 /O <#{Base.encode16(o)}> " <>
              "/U <#{Base.encode16(u)}> /P #{p} >>\nendobj\n"

          id = Base.encode16(@id)

          {"/Encrypt #{num} 0 R /ID [<#{id}><#{id}>] ", body <> object,
           offsets ++ [byte_size(body)]}
      end

    size = length(offsets) + 1

    xref =
      "xref\n0 #{size}\n0000000000 65535 f \n" <>
        Enum.map_join(offsets, &(String.pad_leading("#{&1}", 10, "0") <> " 00000 n \n"))

    body <>
      xref <>
      "trailer\n<< /Size #{size} /Root 1 0 R #{trailer}#{extra}>>\nstartxref\n#{byte_size(body)}\n%%EOF\n"
  end

  defp crypt(opts) do
    user = opts[:user_password]
    owner = opts[:owner_password] || user

    if owner do
      p = -64
      o = rc4(binary_part(md5(pad(owner)), 0, 5), pad(user || ""))
      key = binary_part(md5(pad(user || "") <> o <> <<p::little-signed-32>> <> @id), 0, 5)
      %{o: o, u: rc4(key, @pad), p: p, key: key}
    end
  end

  defp encrypt(nil, _num, data), do: data

  defp encrypt(%{key: key}, num, data),
    do: rc4(binary_part(md5(key <> <<num::little-24, 0::16>>), 0, 10), data)

  defp pad(password), do: binary_part(password <> @pad, 0, 32)
  defp md5(data), do: :crypto.hash(:md5, data)

  defp rc4(key, data) do
    s =
      Enum.reduce(0..255, {Map.new(0..255, &{&1, &1}), 0}, fn i, {s, j} ->
        j = rem(j + s[i] + :binary.at(key, rem(i, byte_size(key))), 256)
        {swap(s, i, j), j}
      end)
      |> elem(0)

    data
    |> :binary.bin_to_list()
    |> Enum.map_reduce({s, 0, 0}, fn byte, {s, i, j} ->
      i = rem(i + 1, 256)
      j = rem(j + s[i], 256)
      s = swap(s, i, j)
      {Bitwise.bxor(byte, s[rem(s[i] + s[j], 256)]), {s, i, j}}
    end)
    |> elem(0)
    |> :binary.list_to_bin()
  end

  defp swap(s, i, j), do: s |> Map.put(i, s[j]) |> Map.put(j, s[i])
end

header = fn page ->
  [[{60, "Invented Builders Manual"}, {460, "Page #{page}"}]]
end

footer = ["Internal use only, invented text"]

manual = fn bodies ->
  for {body, i} <- Enum.with_index(bodies, 1), do: header.(i) ++ body ++ footer
end

files = %{
  # two pages, one statement each: the end-to-end test of the citations
  "two-pages.pdf" =>
    MakePdf.build([["Roofs use a 1.5 mm EPDM membrane."], ["Doors open towards the exit."]]),
  # a table and a word cut by a hyphen at the end of a line
  "table.pdf" =>
    MakePdf.build([
      [
        "Thickness of the insu-",
        "lation by room, as the invented table says.",
        [{60, "Room"}, {200, "Material"}, {380, "Thickness"}],
        [{60, "Kitchen"}, {200, "Cork"}, {380, "30 mm"}],
        [{60, "Attic"}, {200, "Wool"}, {380, "120 mm"}]
      ]
    ]),
  # header and footer on every page; one line also repeated inside each page
  "manual.pdf" =>
    MakePdf.build(
      manual.([
        ["Walls are painted white.", "Check the seal every year.", "First page body ends."],
        ["Floors are of oak.", "Check the seal every year.", "Second page body ends."],
        ["Stairs have a handrail.", "Check the seal every year.", "Third page body ends."],
        ["Windows face south.", "Check the seal every year.", "Fourth page body ends."]
      ])
    ),
  # the second page is blank, like a scan without text
  "blank-page.pdf" =>
    MakePdf.build([["Roofs use a 1.5 mm EPDM membrane."], [], ["Doors open towards the exit."]]),
  "scan.pdf" => MakePdf.build([[], []]),
  "restricted.pdf" =>
    MakePdf.build([["Restricted copying, open without a password."]],
      owner_password: "owner-secret"
    ),
  "password.pdf" =>
    MakePdf.build([["Nobody reads this without the password."]], user_password: "user-secret"),
  "four-pages.pdf" => MakePdf.build(for i <- 1..4, do: ["Invented page number #{i} of the set."]),
  # a title that imitates the line of `pdfinfo` with the number of pages
  "lying-title.pdf" =>
    MakePdf.build(for(i <- 1..4, do: ["Invented sheet #{i}."]), title: "x\nPages:          1"),
  # under a kilobyte, one line of 250,000 letters: what is done to the text must stay linear
  "long-line.pdf" => MakePdf.long_line(250_000),
  "damaged.pdf" => "%PDF-1.4\nthis is not really a portable document\n",
  "not-a-pdf.pdf" => "Plain text that only claims to be a PDF.\n"
}

for {name, bytes} <- files, do: File.write!(Path.join(__DIR__, name), bytes)
