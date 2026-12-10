---
name: dcr-tier-split
description: Derive the two DCR transformKql filters that split ONE Sentinel table between Analytics tier and Data Lake tier, based on the KQL of analytics rules (ANRs) and workbooks. Use when the user provides analytics rule / workbook exports (ARM JSON, YAML, .kql, pasted KQL) and wants to know which rows must stay in Analytics, wants transformKql for the tiering DCR, or asks to update syslogTransformKql / cefTransformKql / customTableTransformKql in the bicepparam. Triggers on "tier split", "which data do my detections need", "derive transformKql from rules", "promotion filter", "Data Lake filter".
---

# dcr-tier-split

Turns detections + workbooks into two **complementary** `transformKql` strings for ONE table
(e.g. `Syslog`, `CommonSecurityLog`) in this repo's tiering DCRs (`templates/syslog-tiering-dcr.bicep`,
`templates/cef-tiering-dcr.bicep`). Tables without a DCR template here (e.g. `Event`) → report only:

| # | Flow | Transform | Meaning |
|---|---|---|---|
| 1 | Analytics (built-in stream, e.g. `Microsoft-Syslog`) | `source \| where <G> \| where <P>` | inclusive: every row any rule/workbook may need |
| 2 | Data Lake (`Custom-<Name>_CL`) | `source \| where <G> \| where iif(<P>, false, true)` | exclusive: exact complement |

`P` = promotion predicate derived from the queries. `G` = optional global filter (e.g. CEF
exclusion) – supplied by the user, never derived; see step 4 for its two modes. The `iif` form
keeps the two flows an exact, null-safe partition and avoids `not()` (unsupported). One table per
run – for another table, run the skill again.

## Soundness rule

`P` may be **broader** than needed (costs money) but never **narrower** (silently breaks
detections). Every broadening ("widening") is listed in the report with its cause. Dropping a
conjunct broadens; dropping a disjunct narrows – never drop a disjunct. The only exception is an
explicit user decision to **exclude** a query (step 4), which is reported as a coverage risk.
Ignore validator/lint hints that would narrow P (e.g. KQLP001 "use `has` instead of `contains`")
or need constructs transforms don't support (e.g. KQLP002 "use `in~`").

## Repo layout (paths relative to the repo root)

| Path | Role for this skill |
|---|---|
| `templates/` | Bicep templates + example `.bicepparam` files. **Read-only for this skill** – never edit them. |
| `templates/modules/` | Helper module(s) used by the DCR templates. |
| `output/` | **Everything this skill writes**: reports, query inventories, saved pasted KQL, generated `.bicepparam` files. |

## References (read when needed)

- `.claude/skills/dcr-tier-split/references/transformkql-support.md` – supported subset,
  deny-list, rewrite table, null semantics, limits. **Read before writing any transform.**
- `.claude/skills/dcr-tier-split/references/extraction-rules.md` – how to derive `P_i` from a
  query (legs, barriers, parse, workbooks, functions). **Read before step 4.**
- `.claude/skills/dcr-tier-split/references/input-formats.md` – where queries live in exports
  (only if the script misses some).

Deployment facts (the skill does not deploy, but mentions these where relevant):
- Order: Data Lake table (`templates/syslog-` / `cef-datalake-table.bicep`) first, then the DCR
  (`templates/syslog-` / `cef-tiering-dcr.bicep`) – DCR validation fails if an `outputStream` table
  is missing (`InvalidOutputTable`).
- The DCR is placed in the workspace's region via the helper module
  `templates/modules/linux-syslog-transport-dcr.bicep` (shared by Syslog and CEF).
- A generated bicepparam is deployed with `az deployment group create -g <rg> -p output/<file>.bicepparam`
  (its `using` line points at the template, so `-f` is optional).

## Workflow

Keep the user informed with one-line progress notes. Use the task list for the steps.
**Question rounds:** step 1 only asks for missing *inputs*. All *decisions* go into ONE batched
round at the end of step 4. The only other question is the apply confirmation in step 8.

### 1. Gather inputs (ask only if missing)
- **Target table** (default `Syslog`) and its built-in stream.
- **Inputs**: paths to exports / `.kql` / YAML, or pasted KQL (save pasted KQL to
  `output/<table>-input/*.kql` so the script can read it).
- **Source bicepparam** (the starting point; default = the example in `templates/`, or a file the
  user names, e.g. an earlier result in `output/`) and the two param names (Analytics / Data Lake):
  | Table | Default source bicepparam | Analytics | Data Lake |
  |---|---|---|---|
  | `Syslog` | `templates/syslog-tiering-dcr.bicepparam` | `syslogTransformKql` | `customTableTransformKql` |
  | `CommonSecurityLog` | `templates/cef-tiering-dcr.bicepparam` | `cefTransformKql` | `customTableTransformKql` |
  | other | – (no template: report only, say so) | | |
  The source file is never modified; the result is written as a new file to `output/` (step 8).

### 2. Inventory
```bash
python3 -I .claude/skills/dcr-tier-split/scripts/extract_queries.py <paths...> --table <Table> --out output/<table>-queries.json
```
Report counts (total / referencing table / disabled / per source type) and script warnings
(including resources skipped for having no query, e.g. Fusion / ML rules).
`sourceType: function` entries are parser bodies → use for function resolution, not as queries.
Queries with `referencesTable: false` but non-empty `parserCalls` (ASIM `_Im_*` / `_ASim_*`,
`invoke`) are candidates that may read the table – they go into the step 4 decision round.
Also eyeball the remaining `referencesTable: false` queries for vendor parser calls the script
can't recognize (a query starting with an unknown identifier instead of a table).

### 3. Schema + input sanity (kql-validator optional)
Check whether `mcp__kql-validator__*` tools are available (load via ToolSearch if deferred).
- **Available:** `get_kql_table` (environment `Sentinel`) for the table's columns and types.
  Drop system columns (`TenantId, Type, _BilledSize, _IsBillable, _ResourceId,
  _SubscriptionId, MG, Id`) to get the **source columns** of the stream. Optionally run
  `validate_kql` on each input query and record results in the report:
  - environment `Sentinel`; profile `Detection` for rules (NRT rules: `target: sentinel-nrt`),
    `Hunting` for workbook queries;
  - workbook queries: substitute tokens first (`{TimeRange}` → `> ago(1d)`, filters on free
    parameters removed), otherwise they don't parse;
  - rule-quality lint (e.g. KQLD001 "must retain TimeGenerated", KQLD006 `take`) is expected
    noise – record it, it does not affect extraction.
  Use `search_kql_schema` / `get_kql_function` to identify unknown identifiers (catalog
  function vs custom table vs unknown).
- **Not available:** take the schema from the user, or from the matching table template in the
  repo (`templates/syslog-datalake-table.bicep` / `templates/cef-datalake-table.bicep` list the Syslog /
  CommonSecurityLog columns). Note "schema not validated" in the report.

Syslog source columns (reference, 2026-11): `TimeGenerated:datetime, CollectorHostName:string,
Computer:string, EventTime:datetime, Facility:string, HostIP:string, HostName:string,
ProcessID:int, ProcessName:string, SeverityLevel:string, SourceSystem:string,
SyslogMessage:string`. CommonSecurityLog: 157 source columns – take them from
`templates/cef-datalake-table.bicep` (`cefColumns`); no G by default (the CEF clause is a Syslog-side filter).

### 4. Derive P_i per query + decision round
Follow `references/extraction-rules.md`. For each query record: legs, kept conjuncts, dropped
time filters, rewrites applied, widenings (with reason). Keep this as the report's per-query
table (write it there directly), not as prose.

Then ask the user **once**, batched (AskUserQuestion or a short list). Include only items that
actually occur:
- **Syslog + CEF on the same connector** – ALWAYS ask when the target table is `Syslog` or
  `CommonSecurityLog`, even if the bicepparam already has a CEF clause: "Do Syslog and CEF
  arrive via the same collector / connector (AMA on the same forwarder)?" Only one direction
  matters: the CEF stream drops non-CEF messages itself, but the Syslog stream ingests CEF
  messages too.
  - **Yes, target `Syslog`:** the Syslog transforms MUST exclude CEF with
    `C = ProcessName !contains "CEF" and SyslogMessage !contains "CEF:0"` (from MS Learn; since
    AMA 1.41 `ProcessName` alone is unreliable, keep both checks). `C` is part of G and always
    in mode **drop** (in BOTH Syslog flows – otherwise CEF lands in the Syslog `_CL` table),
    regardless of the mode the user picks for other G clauses. Combine with other filters per
    the transform forms in step 5; never let P or another clause bypass it.
  - **Yes, target `CommonSecurityLog`:** nothing to add to the CEF transforms. Check the Syslog
    bicepparam (latest `output/syslog-tiering-dcr-*.bicepparam`, else
    `templates/syslog-tiering-dcr.bicepparam`): if `C` is missing from either Syslog transform,
    say so in the report and the final message, and offer to add it (separate change, confirm
    first).
  - **No:** no CEF clause needed; if one exists in the bicepparam, ask whether to keep it
    (harmless, slightly more transform work).
- **Existing transforms** in the bicepparam – classify every clause:
  - clauses excluding data for reasons other than promotion (e.g. a CEF clause when the
    answer above is "no", or a noisy-host exclusion) → propose as **G** and ask the **G mode**:
    - **drop** (default): rows failing G go nowhere → G in both flows (table above).
    - **analytics-exclude**: rows failing G go to Data Lake → Analytics
      `source | where G | where P`, Data Lake `source | where iif(G and P, false, true)`.
    Say what the current bicepparam does (e.g. G only on Analytics = effectively
    analytics-exclude) and what changes (with drop, rows failing G are no longer ingested);
  - all other clauses (e.g. example routing `HostName !startswith "fw-"`) → **replaced by P**,
    confirm.
- **Data Lake table name** (`customTableName`): after this run it receives *all* non-promoted
  rows. If the current name is source-specific (e.g. `Firewall`), keep or rename? (A renamed
  table must be deployed before the DCR, otherwise `InvalidOutputTable`.)
- **Disabled rules** (only if present): include? Default yes, flagged.
- **Hunting queries / saved searches** (only if present): include? Default no.
- **Unresolved function / parser** → provide body | widen (`P_i = true` if it may read the
  table) | exclude (risk accepted – its needs are NOT covered).
- **Watchlist** → provide values | widen (drop conjunct).
- **Workbook parameter enumeration query** (`P_i = true`) → include | exclude (recommended).
- **Free workbook parameters** (`{Hosts}`) are always widened – inform only.

Excluded queries go into the report's "Excluded by user decision" section with an explicit
coverage-risk warning (e.g. "ASIM `_Im_Authentication` reads Syslog via sshd/sudo parsers –
those detections may miss data").

### 5. Build P and the transforms
- `P = P_1 or … or P_n`, simplified per extraction-rules §7.
- If any `P_i` is `true` → `P = true` → whole table stays in Analytics and Data Lake gets
  nothing. Stop and tell the user which queries cause it; offer to refine before continuing.
- Apply rewrites from transformkql-support §3; check the result against the deny-list (§2).
- Build both transforms exactly as in the table at the top (single line, `"` for string
  literals, `@"..."` for regex). Group with normal parentheses (`A or (B and C)`).
- G with mixed modes: split into `G_drop` (incl. the CEF clause `C`) and `G_ax`
  (analytics-exclude):
  - Analytics: `source | where <G_drop> | where <G_ax> | where <P>`
  - Data Lake: `source | where <G_drop> | where iif(<G_ax> and <P>, false, true)`
  Example (Syslog, shared connector, no other G):
  `source | where ProcessName !contains "CEF" and SyslogMessage !contains "CEF:0" | where <P>` and
  `source | where ProcessName !contains "CEF" and SyslogMessage !contains "CEF:0" | where iif(<P>, false, true)`.

### 6. Validate the transforms
- **kql-validator available:** `validate_azure_monitor_transformation` for BOTH transforms
  with the source columns from step 3 (and the same list as `destinationColumns` for the
  Data Lake table, which clones the schema). Pass criteria: `valid: true` with no Error
  diagnostics – **or** `valid: false` where every Error is KQLT003 `'and()'`/`'or()'`/`'where()'`
  (known validator false positive for parentheses, may be fixed already). Fix and re-validate
  on any other Error; report remaining warnings.
- **Not available:** manual check against the deny-list; mark both transforms
  "unvalidated – verify on DCR deployment".
- Both cases: length (warn > 10,000 chars, fail > 65,536). Perf (transform must finish < 20 s
  per batch): count `matches regex` and `contains`-family terms in P (G excluded); above ~20
  regex or ~50 `contains` terms, point it out and suggest `has`/`startswith` equivalents only
  where they are equal-or-broader.

### 7. Coverage checks (for the user to run in Log Analytics)
Checks are built per **leg** and only for queries that contributed to P (not for skipped or
excluded ones). A check = the leg's pipeline **up to (not including) its first barrier**
(extraction-rules §2: `summarize`, `join`, `take`, `top`, …), so aggregate thresholds and
`take` can't hide misses. For multi-leg queries (join/union) build one check per leg.
Workbook queries: `{TimeRange}` → `> ago(1d)`, filters on free parameters removed.
Generate all; validate with `validate_kql` if available (at least the volume query and one
check of each shape: single-leg, join leg, workbook).

1. **Per leg** – leg pipeline with the table replaced by `(<Table> | where iif(<P>, false, true))`
   → expected **0 rows** (nothing the leg needs lands in Data Lake). Catches derivation mistakes;
   cannot prove completeness.
2. **G check** (only if G exists, mode drop) – leg pipeline with the table replaced by
   `(<Table> | where iif(<G>, false, true))` → expected 0 rows; hits mean G drops data the
   query needs.
3. **Volume split** –
   ```kusto
   <Table>
   | where TimeGenerated > ago(7d)
   | extend Tier = case(iif(<G>, false, true), "dropped", <P>, "analytics", "datalake")
   | summarize Rows = count(), GB = round(sum(_BilledSize) / 1e9, 3) by Tier
   ```
   Without G: `case(<P>, "analytics", "datalake")`. With mode analytics-exclude, rows failing G
   are "datalake", not "dropped".
4. **Partition sanity after deployment** – `<Table>` row count vs `<Name>_CL` row count vs
   pre-deployment baseline for the same window.

### 8. Report + apply
1. Write `output/<table>-tier-split-<YYYY-MM-DD>.md` from the skill's `templates/report.md`
   (`.claude/skills/dcr-tier-split/templates/report.md` – not the repo's `templates/` folder).
2. Show the user the bicepparam diff (source vs new for both params, plus `customTableName` if it
   changes). Bicep string escaping: single-quoted string, `\'` for embedded single quotes,
   **every backslash doubled** – `@"deny\s+tcp"` must be written `@"deny\\s+tcp"` (a single `\s`
   is an invalid Bicep escape and fails the build). KQL uses `"` and `@"..."` to avoid more escaping.
3. Only after explicit confirmation, write the result as a **new file**
   `output/<source-name>-<YYYY-MM-DD>.bicepparam` (e.g. `output/syslog-tiering-dcr-2026-12-02.bicepparam`;
   if it exists, append `-2`, `-3`, …):
   - copy the source bicepparam, replace the two transform params (and `customTableName` if changed);
   - rewrite the `using` line to point at the template from `output/`:
     `using '../templates/<x>-tiering-dcr.bicep'`;
   - never modify the source file (no `.orig` needed).
   Then check it compiles: `az bicep build-params --file <new bicepparam> --stdout`. Fallbacks:
   - `az` cannot write `~/.azure` (sandbox): run the standalone `~/.azure/bin/bicep build-params
     <bicepparam> --stdout` with `DOTNET_BUNDLE_EXTRACT_BASE_DIR=$TMPDIR/dn` (a blocked request
     to aka.ms during this is harmless).
   - `Failed to create directory ~/.net/bicep/<hash> … Error code: 13`: local tooling issue
     (`~/.net/bicep` owned by root after an earlier `sudo az`), not a template error. Tell the
     user the fix (`sudo chown -R "$(id -un)":staff ~/.net/bicep`, or set
     `DOTNET_BUNDLE_EXTRACT_BASE_DIR`); don't run sudo yourself.
   - Neither works: say "not compiled" in the report.
4. Final message: counts, size of P, widenings and exclusions summary, file links,
   coverage-check reminder.

## Edge cases
- Query reads the table via `union *` / `search *` → `P_i = true` (widening).
- Same column compared with different case semantics across rules → keep both terms, do not merge.
- Rule references `_CL` tiering table itself (Data Lake) → ignore for promotion, list in report.
- NRT rules: same handling as Scheduled.
