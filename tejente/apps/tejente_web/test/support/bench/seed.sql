-- Volume for the plans of the queries (PF9, SPRINT-156). Synthetic and deterministic: every value comes from
-- `bench.h`, a hash with a fixed seed. It multiplies the rows of a template network that the product itself
-- wrote (`TejenteWeb.Test.OperationsWorld`), so the objects in `data` are the ones the code reads.
-- Only for a database whose name ends in `_bench`. Statements are separated by a line holding only `--;`.
DO $$
BEGIN
  IF current_database() !~ '_bench$' THEN
    RAISE EXCEPTION 'the seed only fills a database whose name ends in _bench, not %', current_database();
  END IF;
END
$$
--;
CREATE SCHEMA IF NOT EXISTS bench
--;
CREATE OR REPLACE FUNCTION bench.h(key text, n bigint) RETURNS bigint
LANGUAGE sql IMMUTABLE AS $$ SELECT mod(abs(mod(hashtextextended(key, 20261229), 1000000007)), greatest(n, 1)) $$
--;
CREATE OR REPLACE FUNCTION bench.word(key text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$ SELECT 'term' || bench.h(key, 3000) $$
--;
-- the instant of row `g`: spread backwards over the year before a fixed day
CREATE OR REPLACE FUNCTION bench.at(g bigint, total bigint) RETURNS timestamptz
LANGUAGE sql IMMUTABLE AS
$$ SELECT timestamptz '2026-12-01 00:00:00Z' - (interval '365 days') * (1 - g::float / greatest(total, 1)) $$
--;
CREATE OR REPLACE FUNCTION bench.iso(at timestamptz) RETURNS text
LANGUAGE sql STABLE AS $$ SELECT to_char(at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') $$
--;
-- `n` copies of the rows of `src` that `cond` keeps, in turn, into `dst`: row `g` (from `first`) takes the
-- template `g mod templates`. `overrides` is column -> SQL expression over `t` (the template) and `g.g`.
CREATE OR REPLACE FUNCTION bench.clone(
  tbl text, src text, dst text, first bigint, n bigint, cond text, overrides jsonb
) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
  cols text;
  exprs text;
  ord text;
  found bigint;
  done bigint;
BEGIN
  IF n <= 0 THEN RETURN 0; END IF;
  SELECT string_agg(quote_ident(attname), ', ' ORDER BY attnum),
         string_agg(
           CASE WHEN attname = 'network_id' THEN quote_literal(dst)
                WHEN overrides ? attname THEN '(' || (overrides ->> attname) || ')'
                ELSE 't.' || quote_ident(attname) END, ', ' ORDER BY attnum)
    INTO cols, exprs
    FROM pg_attribute
   WHERE attrelid = ('knowledge.' || tbl)::regclass AND attnum > 0 AND NOT attisdropped
     AND attidentity = '' AND attgenerated = '';
  SELECT CASE WHEN count(*) > 0 THEN 'x.seq' ELSE 'x.ctid' END INTO ord FROM pg_attribute
   WHERE attrelid = ('knowledge.' || tbl)::regclass AND attname = 'seq';
  EXECUTE format('SELECT count(*) FROM knowledge.%I x WHERE x.network_id = $1 AND (%s)', tbl, cond)
    INTO found USING src;
  IF found = 0 THEN
    RAISE EXCEPTION 'no template row in knowledge.% of % where %', tbl, src, cond;
  END IF;
  EXECUTE format(
    'INSERT INTO knowledge.%I (%s) SELECT %s FROM '
    '(SELECT x.*, row_number() OVER (ORDER BY %s) - 1 AS rn FROM knowledge.%I x '
    ' WHERE x.network_id = $1 AND (%s)) t '
    'JOIN generate_series($2, $2 + $3 - 1) AS g(g) ON mod(g.g, $4) = t.rn ORDER BY g.g',
    tbl, cols, exprs, ord, tbl, cond) USING src, first, n, found;
  GET DIAGNOSTICS done = ROW_COUNT;
  RETURN done;
END
$$
--;
-- Fills network `dst` from the template `src` with the sizes of `s`.
CREATE OR REPLACE FUNCTION bench.seed(src text, dst text, s jsonb) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
  claims bigint := (s ->> 'claims')::bigint;
  events bigint := (s ->> 'events')::bigint;
  handoffs bigint := (s ->> 'handoffs')::bigint;
  works bigint := (s ->> 'works')::bigint;
  documents bigint := (s ->> 'documents')::bigint;
  vectors bigint := (s ->> 'vectors')::bigint;
  usage bigint := (s ->> 'usage')::bigint;
  dims int := (s ->> 'dimensions')::int;
  -- claims by state: the rest is active
  disputed bigint;
  suspect bigint;
  proposed bigint;
  expired bigint;
  active bigint;
  gaps bigint;
  pointers bigint;
  entities bigint;
  skills bigint;
  cases bigint;
  data_of text;
BEGIN
  IF current_database() !~ '_bench$' THEN
    RAISE EXCEPTION 'the seed only fills a database whose name ends in _bench, not %', current_database();
  END IF;

  disputed := greatest(claims / 100, 2);
  suspect := greatest(claims / 50, 2);
  proposed := greatest(claims / 50, 2);
  expired := greatest(claims / 50, 2);
  active := claims - disputed - suspect - proposed - expired;
  gaps := greatest(claims / 20, 4);
  pointers := greatest(claims / 50, 4);
  entities := greatest(claims / 20, 4);
  skills := greatest(claims / 500, 4);
  cases := greatest(claims / 50, 4);

  -- claims: ids claim_bench_1..claims; active first, then disputed, suspect, proposed and expired
  data_of := $e$jsonb_set(jsonb_set(jsonb_set(t.data, '{f,id}', to_jsonb('claim_bench_' || g.g)),
    '{f,text}', to_jsonb(CASE WHEN g.g % 100 = 7
      THEN 'The wholesale settlement of the ' || bench.word('s' || g.g) || ' supplier closes monthly at Ledger.'
      ELSE 'The ' || bench.word('a' || g.g) || ' ' || bench.word('b' || g.g) || ' of the '
        || bench.word('c' || g.g) || ' is ' || bench.word('d' || g.g) || ' every ' || bench.word('e' || g.g) || '.' END)),
    '{f,source,$am,location}', to_jsonb('drive://bench/' || (g.g % 500)))$e$;

  PERFORM bench.clone('claims', src, dst, b.first, b.n, format('x.state = %L AND x.id NOT LIKE %L', b.state, 'claim\_bench%'),
    jsonb_build_object(
      'id', $e$'claim_bench_' || g.g$e$,
      'source_location', $e$'drive://bench/' || (g.g % 500)$e$,
      'data', CASE b.state
        WHEN 'proposed' THEN format('jsonb_set(%s, %L, to_jsonb(%L || (1 + g.g %% %s)))', data_of, '{f,about}', 'claim_bench_', active)
        ELSE data_of END))
  FROM (VALUES ('active', 1::bigint, active), ('disputed', 1 + active, disputed),
               ('suspect', 1 + active + disputed, suspect), ('proposed', 1 + active + disputed + suspect, proposed))
       AS b(state, first, n);

  PERFORM bench.clone('claims', src, dst, claims - expired + 1, expired, $c$x.state = 'active' AND x.id NOT LIKE 'claim\_bench%'$c$,
    jsonb_build_object(
      'id', $e$'claim_bench_' || g.g$e$,
      'state', $e$'expired'$e$,
      'valid_until', 'bench.at(g.g, ' || claims || ')',
      'source_location', $e$'drive://bench/' || (g.g % 500)$e$,
      'data', 'jsonb_set(' || data_of || $e$, '{f,state}', '{"$a": "expired"}')$e$));

  -- the history: one save of each claim, and an older one of a fifth of them
  INSERT INTO knowledge.claim_states (network_id, id, area, recorded_at, snapshot)
  SELECT c.network_id, c.id, c.area, bench.at(n.g, claims) - interval '30 days', c.data
    FROM knowledge.claims c
    CROSS JOIN LATERAL (SELECT substr(c.id, 13)::bigint AS g) n
   WHERE c.network_id = dst AND c.id LIKE 'claim\_bench\_%' AND n.g % 5 = 0;
  INSERT INTO knowledge.claim_states (network_id, id, area, recorded_at, snapshot)
  SELECT c.network_id, c.id, c.area, bench.at(substr(c.id, 13)::bigint, claims), c.data
    FROM knowledge.claims c WHERE c.network_id = dst AND c.id LIKE 'claim\_bench\_%';

  -- words: the text of each claim, and a phrasing of one in twenty
  INSERT INTO knowledge.lexical_index (network_id, id, area, kind, text, meta, claim_id, origin)
  SELECT dst, c.id, c.area, 'claim', c.data -> 'f' ->> 'text',
         jsonb_build_object('$am', jsonb_build_object('area', c.area, 'kind', jsonb_build_object('$a', 'claim'),
           'type', jsonb_build_object('$a', 'fact'), 'origin', jsonb_build_object('$a', 'text'), 'claim_id', c.id)),
         c.id, 'text'
    FROM knowledge.claims c
   WHERE c.network_id = dst AND c.id LIKE 'claim\_bench\_%' AND c.state <> 'proposed';
  INSERT INTO knowledge.lexical_index (network_id, id, area, kind, text, meta, claim_id, origin)
  SELECT dst, l.id || '#q1', l.area, 'claim', 'Which ' || bench.word('q' || l.id) || ' applies to ' || l.text,
         jsonb_set(jsonb_set(l.meta, '{$am,origin}', '{"$a": "alias"}'), '{$am,version}', '1'), l.id, 'alias'
    FROM knowledge.lexical_index l
   WHERE l.network_id = dst AND l.origin = 'text' AND bench.h(l.id, 20) = 0;

  INSERT INTO knowledge.question_cache (network_id, claim, version, question, questions)
  SELECT dst, c.id, 1, 'When does ' || bench.word('q' || c.id) || ' apply?',
         jsonb_build_array('When does ' || bench.word('q' || c.id) || ' apply?')
    FROM knowledge.claims c
   WHERE c.network_id = dst AND c.id LIKE 'claim\_bench\_%' AND c.state = 'active' AND bench.h(c.id, 20) = 0;

  -- what the claims depend on: each suspect on a disputed one, and one in five active on another
  INSERT INTO knowledge.edges (network_id, from_node, to_node, type)
  SELECT dst, 'claim_bench_' || (active + disputed + g), 'claim_bench_' || (active + 1 + g % disputed), 'depends_on'
    FROM generate_series(1, suspect) g
  UNION ALL
  SELECT dst, 'claim_bench_' || g, 'claim_bench_' || (1 + bench.h('edge' || g, g - 1)), 'depends_on'
    FROM generate_series(2, active) g WHERE g % 5 = 0;

  PERFORM bench.clone('disputes', src, dst, 1, disputed, 'x.id NOT LIKE ''dispute\_bench%''',
    jsonb_build_object(
      'id', $e$'dispute_bench_' || g.g$e$,
      'claim', format('%L || (%s + g.g)', 'claim_bench_', active),
      'data', format($e$jsonb_set(jsonb_set(t.data, '{f,id}', to_jsonb('dispute_bench_' || g.g)),
        '{f,claim}', to_jsonb(%L || (%s + g.g)))$e$, 'claim_bench_', active)));

  -- events: of every type of the template, each on a stream of its own kind
  PERFORM bench.clone('events', src, dst, 1, events, 'x.id NOT LIKE ''event\_bench%''',
    jsonb_build_object(
      'id', $e$'event_bench_' || g.g$e$,
      'at', 'bench.at(g.g, ' || events || ')',
      'stream', format($e$split_part(t.stream, ':', 1) || ':' || split_part(t.stream, ':', 1) || '_bench_' || (1 + g.g %% %s)$e$, claims),
      'data', format($e$jsonb_set(jsonb_set(jsonb_set(t.data, '{$am,id}', to_jsonb('event_bench_' || g.g)),
        '{$am,at,$dt}', to_jsonb(bench.iso(bench.at(g.g, %1$s)))),
        '{$am,stream}', to_jsonb(split_part(t.stream, ':', 1) || ':' || split_part(t.stream, ':', 1) || '_bench_' || (1 + g.g %% %2$s)))$e$,
        events, claims)));

  -- handoffs: one in a hundred to the member who asks, half of them superseded
  PERFORM bench.clone('handoffs', src, dst, 1, handoffs, 'x.id NOT LIKE ''handoff\_bench%''',
    jsonb_build_object(
      'id', $e$'handoff_bench_' || g.g$e$,
      'data', format($e$jsonb_set(jsonb_set(jsonb_set(jsonb_set(jsonb_set(jsonb_set(t.data,
        '{f,id}', to_jsonb('handoff_bench_' || g.g)),
        '{f,to}', to_jsonb(CASE WHEN g.g %% 100 = 0 THEN 'boss' ELSE 'p' || (g.g %% 200) END)),
        '{f,sender}', to_jsonb('p' || ((g.g + 7) %% 200))),
        '{f,messages,0,$am,by}', to_jsonb('p' || ((g.g + 7) %% 200))),
        '{f,anchor,$am,id}', to_jsonb('claim_bench_' || (1 + g.g %% %1$s))),
        '{f,status,$a}', to_jsonb(CASE WHEN g.g %% 2 = 0 THEN 'open' ELSE 'superseded' END))$e$, claims)));

  -- works: four in five done; one in a hundred of the member who asks
  PERFORM bench.clone('work_items', src, dst, 1, works, $c$x.id NOT LIKE 'work\_bench%' AND x.case_id IS NULL$c$,
    jsonb_build_object(
      'id', $e$'work_bench_' || g.g$e$,
      'state', $e$CASE WHEN g.g % 5 = 0 THEN 'open' ELSE 'done' END$e$,
      'data', format($e$jsonb_set(jsonb_set(jsonb_set(jsonb_set(t.data,
        '{f,id}', to_jsonb('work_bench_' || g.g)),
        '{f,state,$a}', to_jsonb(CASE WHEN g.g %% 5 = 0 THEN 'open' ELSE 'done' END)),
        '{f,links,0,$am,id}', to_jsonb('claim_bench_' || (1 + g.g %% %s))),
        '{f,assignees,0,$am,id}', to_jsonb(CASE WHEN g.g %% 100 = 0 THEN 'boss' ELSE 'p' || (g.g %% 200) END))$e$, claims)));

  -- documents in custody, four fragments each
  PERFORM bench.clone('documents', src, dst, 1, documents, $c$x.id NOT LIKE 'document\_bench%' AND x.data -> 'f' ->> 'title' LIKE '% minutes'$c$,
    jsonb_build_object(
      'id', $e$'document_bench_' || g.g$e$,
      'data', $e$jsonb_set(jsonb_set(jsonb_set(jsonb_set(t.data,
        '{f,id}', to_jsonb('document_bench_' || g.g)),
        '{f,title}', to_jsonb(bench.word('t' || g.g) || ' report')),
        '{f,versions,0,$am,sha256}', to_jsonb('sha256:' || md5('d' || g.g))),
        '{f,versions,0,$am,vault_ref}', to_jsonb('vault_' || md5('d' || g.g)))$e$));
  INSERT INTO knowledge.document_fragments
    (network_id, id, document_id, version, position, area, text, text_hash, version_sha256, vector_id)
  SELECT dst, d.id || ':v1:' || p, d.id, 1, p, d.area,
         bench.word('f' || d.id || p) || ' ' || bench.word('g' || d.id || p) || ' ' || bench.word('h' || d.id || p)
           || CASE WHEN bench.h(d.id || p, 100) = 0 THEN ' harbour levy quorum meeting minutes.' ELSE '.' END,
         md5(d.id || p), 'sha256:' || md5(d.id), 'fragment:' || d.id || ':' || md5(d.id || p)
    FROM knowledge.documents d, generate_series(0, 3) p
   WHERE d.network_id = dst AND d.id LIKE 'document\_bench\_%';
  INSERT INTO knowledge.claim_fragments (network_id, claim_id, fragment_id, excerpt)
  SELECT dst, 'claim_bench_' || g, 'document_bench_' || g || ':v1:0', 'excerpt ' || g
    FROM generate_series(1, least(documents, active)) g;

  -- vectors: of the first claims, and a fifth as many of fragments
  INSERT INTO knowledge.vector_index (network_id, id, area, kind, model, embedding, meta, claim_id, origin)
  SELECT dst, v.id, v.area, v.kind, m.model,
         (SELECT array_agg((bench.h(v.id || ':' || i, 2001) - 1000)::real / 1000 ORDER BY i)
            FROM generate_series(1, dims) i)::vector,
         jsonb_build_object('$am', jsonb_build_object('area', v.area, 'kind', jsonb_build_object('$a', v.kind),
           'origin', jsonb_build_object('$a', 'text'), 'model', m.model, 'version', 1, 'claim_id', v.id)),
         v.id, 'text'
    FROM (
      (SELECT c.id, c.area, 'claim' AS kind FROM knowledge.claims c
        WHERE c.network_id = dst AND c.id LIKE 'claim\_bench\_%' AND c.state <> 'proposed'
        ORDER BY substr(c.id, 13)::bigint LIMIT vectors - vectors / 5)
      UNION ALL
      (SELECT f.vector_id, f.area, 'fragment' FROM knowledge.document_fragments f
        WHERE f.network_id = dst AND f.document_id LIKE 'document\_bench\_%'
        ORDER BY md5(f.id) LIMIT vectors / 5)
    ) v
    CROSS JOIN (SELECT model FROM knowledge.vector_index WHERE network_id = src LIMIT 1) m;

  -- the queries answered
  PERFORM bench.clone('usage_log', src, dst, 1, usage, $c$x.data -> '$am' ->> 'actor' NOT LIKE 'p%'$c$,
    jsonb_build_object(
      'at', 'bench.at(g.g, ' || usage || ')',
      'areas', $e$CASE WHEN g.g % 3 = 0 THEN ARRAY['area-' || (1 + g.g % 2)] END$e$,
      'result_ids', format($e$ARRAY['claim_bench_' || (1 + bench.h('u' || g.g, %s)), 'claim_bench_' || (1 + bench.h('v' || g.g, %s))]$e$, claims, claims),
      'data', format($e$jsonb_set(jsonb_set(t.data, '{$am,at,$dt}', to_jsonb(bench.iso(bench.at(g.g, %s)))),
        '{$am,actor}', to_jsonb('p' || (g.g %% 200)))$e$, usage)));

  PERFORM bench.clone('gaps', src, dst, 1, gaps, 'x.id NOT LIKE ''gap\_bench%''',
    jsonb_build_object(
      'id', $e$'gap_bench_' || g.g$e$,
      'data', $e$jsonb_set(jsonb_set(t.data, '{f,id}', to_jsonb('gap_bench_' || g.g)),
        '{f,question}', to_jsonb('Who signs the ' || bench.word('gap' || g.g) || ' annex ' || g.g || '?'))$e$));

  -- entities and pointers, linked to claims
  PERFORM bench.clone('entities', src, dst, 1, entities, $c$x.id NOT LIKE 'entity\_bench%' AND x.data -> 'f' ->> 'name' <> 'Ledger'$c$,
    jsonb_build_object(
      'id', $e$'entity_bench_' || g.g$e$,
      'data', $e$jsonb_set(jsonb_set(t.data, '{f,id}', to_jsonb('entity_bench_' || g.g)),
        '{f,name}', to_jsonb('Desk ' || bench.word('n' || g.g) || ' ' || g.g))$e$));
  INSERT INTO knowledge.entity_names (network_id, entity_id, key)
  SELECT dst, id, lower(data -> 'f' ->> 'name') FROM knowledge.entities
   WHERE network_id = dst AND id LIKE 'entity\_bench\_%';
  INSERT INTO knowledge.entity_links (network_id, entity_id, type, target_id)
  SELECT dst, 'entity_bench_' || (1 + g % entities), 'claim', 'claim_bench_' || (1 + bench.h('el' || g, claims))
    FROM generate_series(1, entities * 4) g ON CONFLICT DO NOTHING;
  PERFORM bench.clone('pointers', src, dst, 1, pointers, 'x.id NOT LIKE ''pointer\_bench%''',
    jsonb_build_object(
      'id', $e$'pointer_bench_' || g.g$e$,
      'destination', format($e$'entity_bench_' || (1 + g.g %% %s)$e$, entities),
      'data', format($e$jsonb_set(jsonb_set(jsonb_set(t.data, '{f,id}', to_jsonb('pointer_bench_' || g.g)),
        '{f,name}', to_jsonb(bench.word('p' || g.g) || ' balance ' || g.g)),
        '{f,destination}', to_jsonb('entity_bench_' || (1 + g.g %% %s)))$e$, entities)));
  INSERT INTO knowledge.pointer_links (network_id, pointer_id, from_type, from_id, use_note)
  SELECT dst, 'pointer_bench_' || (1 + g % pointers), 'claim', 'claim_bench_' || (1 + bench.h('pl' || g, claims)),
         'Check it.'
    FROM generate_series(1, pointers * 3) g ON CONFLICT DO NOTHING;

  PERFORM bench.clone('skills', src, dst, 1, skills, 'x.id NOT LIKE ''skill\_bench%''',
    jsonb_build_object(
      'id', $e$'skill_bench_' || g.g$e$,
      'name', $e$'bench-' || g.g$e$,
      'data', $e$jsonb_set(jsonb_set(t.data, '{f,id}', to_jsonb('skill_bench_' || g.g)),
        '{f,name}', to_jsonb('bench-' || g.g))$e$));
  PERFORM bench.clone('skill_versions', src, dst, 1, skills * 2, $c$x.id NOT LIKE 'skillv\_bench%' AND x.state = 'approved'$c$,
    jsonb_build_object(
      'id', $e$'skillv_bench_' || g.g$e$,
      'skill_id', format($e$'skill_bench_' || (1 + g.g %% %s)$e$, skills),
      'data', format($e$jsonb_set(jsonb_set(t.data, '{f,id}', to_jsonb('skillv_bench_' || g.g)),
        '{f,skill_id}', to_jsonb('skill_bench_' || (1 + g.g %% %s)))$e$, skills)));

  PERFORM bench.clone('cases', src, dst, 1, cases, 'x.id NOT LIKE ''case\_bench%''',
    jsonb_build_object(
      'id', $e$'case_bench_' || g.g$e$,
      'data', $e$jsonb_set(jsonb_set(t.data, '{f,id}', to_jsonb('case_bench_' || g.g)),
        '{f,name}', to_jsonb(bench.word('case' || g.g) || ' client ' || g.g))$e$));
END
$$
