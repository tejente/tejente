---
id: SPRINT-043
title: "Renombrado a Tejente 1/2: script reproducible, probado sobre una copia"
slug: rename-tejente-script
status: done
priority: 90
created_at: 2026-12-18
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [rename, tejente]
---

# SPRINT-043 — Renombrado a Tejente 1/2: script reproducible, probado sobre una copia

## Objetivo

Existe en el repo un script que renombra todo el proyecto a Tejente y deja en verde la verificación completa sobre una copia, sin cambiar todavía el código del repo.

## Contexto

- Work `work_be653296-fbe8-40bf-bf57-8c7e7c56cfc5`.
- Hay un prototipo ensayado el 2026-12-18 (anexo): 1.329 ficheros, 5.429 referencias; 3.164 tests, fronteras, formato, gettext y migraciones en verde. Quedó `credo --strict` con 74 `alias` desordenados y 21 sugerencias de crear alias.
- Varios arreglos del ensayo se hicieron a mano y hay que meterlos en el script (ver Dentro).

## Alcance

### Dentro

- `tools/rename_tejente/` (fuera de la carpeta que se renombra): modo de prueba y modo aplicar, con `git mv`, idempotente.
- Reescritura de módulos leyendo el árbol sintáctico, respetando alias locales y multialias.
- Plantillas `~H`, `.heex`, `rel/` y nombres dentro de textos: `-r EventBus.TestRepo` en `mix.exs`, la búsqueda de `EventBus.Migration` en `migration_check.ex` y sus tests, y los comentarios `# expect:` de `boundary_violations/`.
- Mover `apps/<ctx>/lib|test/<ctx>` a `lib|test/tejente/<ctx>` y ajustar las rutas que dependan de ello (no probado en el ensayo).
- Ordenar alias y crear los que pida credo, desde el script.
- Regenerar los `migrations.lock`.
- Variables `TEJENTE_*` → `TEJENTE_*` en `runtime.exs`, código, Makefile, Dockerfile, `.env.example`, scripts, mensajes de error y docs vigentes (el prototipo no lo hace).
- Rutas en `.github/workflows`, imagen `ghcr.io/tejente/tejente`, scripts, `CLAUDE.md`, docs vigentes y sprints en `sprints/queue/`.
- Fallar al final si queda un nombre antiguo que no esté en la lista de excepciones.

### Fuera

- Aplicar el renombrado al repo (SPRINT-044).
- Compatibilidad con los nombres antiguos de las variables (SPRINT-044).
- Nombre del repo de GitHub y carpeta raíz.

## Plan de implementación

1. Partir del prototipo del anexo y añadir tests pequeños del reescritor (alias sombreado, multialias, `~H`, idempotencia).
2. Cubrir los arreglos manuales y el movimiento de ficheros.
3. Resolver credo.
4. Aplicar sobre una copia de `origin/dev` y correr la verificación completa.

## Decisiones ya tomadas

- Carpeta `tejente/` → `tejente/`; la raíz del repo no se renombra (Ricardo, 2026-12-18).
- `TejenteWeb` → `TejenteWeb`; `Tejente.Umbrella` → `Tejente.Umbrella`; app `:tejente_web` → `:tejente_web`; release y bases `tejente*` → `tejente*`.
- `Knowledge`, `KnowledgeContracts`, `Networks`, `NetworksContracts`, `Accounts`, `AccountsContracts`, `EventBus` y `Shared` pasan a `Tejente.*`. Las apps OTP de los contextos (`:knowledge`, `:networks`...) y los esquemas de base de datos no cambian.
- No tocar `../tejente` (referencia TypeScript), `sprints/done`, planes antiguos ni decisiones ya escritas.
- No renombrar `CreateTejenteStatus` como si fuera el producto: es la tabla de estado de redes de `Knowledge`.
- Las variables `TEJENTE_*` pasan a `TEJENTE_*` (Ricardo, 2026-12-18).
- Regenerar los `migrations.lock` está permitido en este renombrado: cambia la huella porque las migraciones nombran `EventBus.Migration` y otros módulos, no lo que ejecutan. Comprobación: el diff de cada migración solo cambia nombres de módulo y las versiones son las mismas.
### Decisión de Ricardo, 2026-12-19 (manda sobre cualquier línea anterior que la contradiga)

- Renombrado completo y lo más limpio posible: todos los nombres antiguos del producto pasan a Tejente.
- Se publicará una instancia nueva desde cero: **no** hay compatibilidad con datos, variables ni nombres antiguos. Nada de traducir en `Codec`, nada de fallback `TEJENTE_*`, nada de migraciones de datos.
- Se pueden editar las migraciones ya escritas. Los nombres cortos `kn` también cambian: rol `tejente_app`, función `tejente_words`, canales `tejente_events` y `tejente_pending`, `mix kn.*`, proyecto compose `tejente`, prefijos temporales.
- `create_tejente_status` se renombra a `create_network_status`.
- Solo conservan el nombre antiguo: el historial (`sprints/done` y `cancelled`, `docs/plans`, `DECISIONS.md`, `MIGRATION-NOTES.md`, `MIGRATION-ELIXIR.md`, `CHANGELOG.md`), la referencia TypeScript `tejente/` y las menciones a ella, y el propio script.
- Los manuales de despliegue nombran los recursos de la instancia nueva, no los de Coolify actual.
- La exportación de los datos actuales a la instancia nueva es un trabajo aparte, fuera de estos sprints.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Sobre una copia limpia de `origin/dev`, aplicar el script y ejecutar `scripts/verify.sh` en la carpeta `tejente/` termina con «verify: all green», sin ningún retoque manual.
- [ ] Ejecutar el script una segunda vez no produce ningún cambio.
- [ ] El modo de prueba no modifica ningún fichero.
- [ ] La PR no cambia ningún fichero de `tejente/`.
- [ ] Tras aplicar, no queda ningún nombre antiguo (`Tejente`, `tejente`, `tejente`, `TEJENTE_`, `tejente_`, `kn-`, `kn.`) fuera de las excepciones de la decisión del 2026-12-19; una base vacía migra desde cero.

## Verificación

```bash
cp -R . "$(mktemp -d)/copia"   # y en la copia:
elixir tools/rename_tejente/rename.exs . apply
cd tejente && mix deps.get && scripts/verify.sh
```

## Riesgos y límites

- Riesgo central: que el reescritor prefije un nombre que era un alias local.
- Las bases de tests `tejente_*` hay que crearlas; borrar solo las que cree la prueba.
- No tocar producción ni secretos.

## Detalle del ensayo (2026-12-18)

Hecho sobre una copia de `f1c2ea7`, **antes** de fusionarse SPRINT-037: el código de ese sprint no está ensayado. Pasos, en orden:

1. Copiar con `git archive`, copiar `deps` y ejecutar `mix deps.get` (la local tenía `phoenix_live_view` atrasado).
2. Ejecutar el anexo en modo `apply` y después mover la carpeta a `tejente/` a mano. La segunda pasada no cambió nada (comprobado antes de los arreglos manuales). El anexo ya incluye las plantillas `~H`; sin eso `layouts.ex` no compilaba.
3. Arreglos manuales, que el anexo **no** hace:
   - `boundary_violations/*.ex`: los `# expect:` son expresiones regulares, así que quedan como `Tejente\.Knowledge`, etc. Sin esto fallaban 5 de 8.
   - `apps/event_bus/mix.exs`: `-r EventBus.TestRepo` → `-r Tejente.EventBus.TestRepo`.
   - `apps/event_bus/lib/event_bus/migration_check.ex` (líneas 230 y 238 en `f1c2ea7`): la expresión y el mensaje que buscan `EventBus.Migration.change`.
   - `apps/event_bus/test/event_bus/*_test.exs`: todas las menciones `EventBus.Test*` y `EventBus.Migration.change` dentro de textos, también las que no empiezan por comillas (la primera pasada dejó una).
   - `mix format` en la raíz y en cada app.
   - `migrations.lock` de `accounts`, `knowledge` y `networks`: `mix ddd.check_migrations --lock` no sobrescribe huellas; hubo que borrarlos y regenerarlos.
4. Verificación: `scripts/verify.sh` completo una vez (1.344 tests web en verde; fallaron formato, credo, fronteras y los tests de las demás apps porque no existía `tejente_test`). Tras los arreglos, cada app no web en paralelo con su base (`TEST_DB_SUFFIX` distinto, `mix do ecto.create + ecto.migrate` y `mix do --app <app> test --include outbox_e2e`), fronteras y migraciones aparte. No se repitió `verify.sh` entero de una vez.

## Anexo: prototipo

Punto de partida, no solución final. Se ejecuta dentro de la carpeta del código: `elixir rename.exs . apply`.

```elixir
# Prototype: Tejente* -> Tejente*, and every bounded context under Tejente.
[root, mode] = System.argv()
roots = ~w(Knowledge KnowledgeContracts Networks NetworksContracts Accounts AccountsContracts EventBus Shared)a
File.cd!(root)

files =
  Path.wildcard("**/*", match_dot: true)
  |> Enum.reject(&(String.starts_with?(&1, ["deps/", "_build/", "docs/"]) or File.dir?(&1)))
  |> Enum.reject(&(&1 =~ ~r{priv/static/(assets|cache_manifest)|erl_crash}))

defmodule R do
  def edits(src, file, roots) do
    ast = Code.string_to_quoted!(src, columns: true, token_metadata: true, file: file)
    shadow = shadowed(ast)
    {_, acc} = walk(ast, {roots, shadow}, 0, [])
    Enum.uniq(acc)
  end

  # names bound by `alias A.B` / `as:` inside the file: a later `B.x` is not the top level module
  defp shadowed(ast) do
    {_, s} =
      Macro.prewalk(ast, MapSet.new(), fn
        {:alias, _, [{:__aliases__, _, parts} | rest]} = n, s when length(parts) > 1 ->
          as = case rest do
            [[{_, {:__aliases__, _, [a]}} | _]] -> a
            _ -> List.last(parts)
          end
          {n, MapSet.put(s, as)}

        {:alias, _, [{{:., _, [_, :{}]}, _, inner}]} = n, s ->
          {n, Enum.reduce(inner, s, fn {:__aliases__, _, p}, s -> MapSet.put(s, List.last(p)); _, s -> s end)}

        n, s ->
          {n, s}
      end)

    s
  end

  # multi alias: only the base is absolute, the names inside the braces are relative
  defp walk({{:., _, [base, :{}]}, _, _inner} = n, ctx, depth, acc) do
    {_, acc} = walk(base, ctx, depth, acc)
    {n, acc}
  end

  defp walk({:defmodule, _, [name, body]} = n, ctx, depth, acc) do
    acc = if depth == 0, do: elem(walk(name, ctx, depth, acc), 1), else: acc
    {_, acc} = walk(body, ctx, depth + 1, acc)
    {n, acc}
  end

  defp walk({:__aliases__, meta, [first | _] = parts} = n, {roots, shadow}, _d, acc) when is_atom(first) do
    if first in roots and (length(parts) >= 1) and not MapSet.member?(shadow, first),
      do: {n, [{meta[:line], meta[:column], first} | acc]},
      else: {n, acc}
  end

  defp walk({a, _, b} = n, ctx, d, acc) do
    {_, acc} = walk(a, ctx, d, acc)
    {_, acc} = walk(b, ctx, d, acc)
    {n, acc}
  end

  defp walk({a, b} = n, ctx, d, acc) do
    {_, acc} = walk(a, ctx, d, acc)
    {_, acc} = walk(b, ctx, d, acc)
    {n, acc}
  end

  defp walk(l, ctx, d, acc) when is_list(l),
    do: {l, Enum.reduce(l, acc, fn x, acc -> elem(walk(x, ctx, d, acc), 1) end)}

  defp walk(x, _, _, acc), do: {x, acc}

  def apply_edits(src, edits, file) do
    lines = String.split(src, "\n")

    edits
    |> Enum.sort_by(fn {l, c, _} -> {-l, -c} end)
    |> Enum.reduce(lines, fn {l, c, first}, lines ->
      List.update_at(lines, l - 1, fn line ->
        {a, b} = String.split_at(line, c - 1)

        if String.starts_with?(b, Atom.to_string(first)) do
          a <> "Tejente." <> b
        else
          IO.puts("MISMATCH #{file}:#{l}:#{c} #{first}")
          line
        end
      end)
    end)
    |> Enum.join("\n")
  end

  def text(s) do
    s
    |> String.replace("tejente", "tejente")
    |> String.replace("TejenteWeb", "TejenteWeb")
    |> String.replace("tejente_web", "tejente_web")
    |> String.replace(~r/(?<!Create)(?<!create_)Tejente(?!Status)/, "Tejente")
    |> String.replace(~r/(?<!create_)tejente(?!_status)/, "tejente")
  end
end

{n_files, n_edits} =
  Enum.reduce(files, {0, 0}, fn file, {nf, ne} ->
    src = File.read!(file)

    if String.valid?(src) do
      {out, count} =
        if Path.extname(file) in [".ex", ".exs"] do
          edits = R.edits(src, file, roots)
          {R.apply_edits(src, edits, file), length(edits)}
        else
          {src, 0}
        end

      # module names written inside templates and shell commands, outside the Elixir syntax tree
      out =
        if Path.extname(file) in [".heex"] or String.starts_with?(file, "rel/"),
          do: String.replace(out, ~r/(<\/?|eval ")(Knowledge|Networks|Accounts|EventBus|Shared)\./, "\\1Tejente.\\2."),
          else: out

      # ~H templates are strings for the parser
      out =
        if Path.extname(file) == ".ex" do
          Regex.replace(~r/~H""".*?"""/s, out, fn block ->
            Regex.replace(~r/(?<![\w.])(Knowledge|Networks|Accounts|EventBus|Shared)(?=\.[A-Z])/, block, "Tejente.\\1")
          end)
        else
          out
        end

      out = R.text(out)

      if out != src do
        if mode == "apply", do: File.write!(file, out)
        {nf + 1, ne + count}
      else
        {nf, ne}
      end
    else
      {nf, ne}
    end
  end)

if mode == "apply" do
  Path.wildcard("**/*tejente*")
  |> Enum.reject(&(String.starts_with?(&1, ["deps/", "_build/", "docs/"]) or &1 =~ "create_tejente_status"))
  |> Enum.sort_by(&(-length(Path.split(&1))))
  |> Enum.each(fn p ->
    File.rename!(p, Path.join(Path.dirname(p), R.text(Path.basename(p))))
  end)
end

IO.puts("#{mode}: #{n_files} files changed, #{n_edits} module references prefixed")
```

## Registro de ejecución

> Esta sección la rellena el orquestador, no quien escribe el sprint.

- Inicio:
- Rama:
- Worktree:
- Agente ejecutor:
- PR:
- CI:
- Revisión:
- Merge (commit):
- Fin:
- Notas / bloqueos:
- Start: 2026-12-19T11:53:02+01:00
- Branch: sprint/sprint-043-rename-tejente-script
- PR: PR 74
- End: 2026-12-19T13:09:05+01:00
