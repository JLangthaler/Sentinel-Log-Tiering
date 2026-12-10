# Extracting the promotion predicate P from detection / workbook KQL

Goal: for every input query Q, find a row predicate `P_i` over the **source columns of the target
table T** such that running Q against `T | where P_i` returns the same result as running it
against all of T. Then `P = P_1 or P_2 or … or P_n`.

## 0. Soundness rule (never break this)

`P_i` may be **broader** than strictly needed (costs Analytics ingestion) but never **narrower**
(silently breaks a detection). When unsure: drop the conjunct (→ broader) and record a
*widening* in the report with the reason.

Representation: work in conjunctive form per leg – `P_leg = c1 and c2 and …`. Dropping a conjunct
always broadens. Dropping a disjunct (inside an `or`) NARROWS – never do that; if one side of an
`or` cannot be translated, the whole `or` group becomes `true` (dropped as conjunct).

## 1. Find the legs

A *leg* is one place where Q reads T. Every leg contributes independently: `P_i = OR(P_leg)`.

| Pattern | Legs |
|---|---|
| `T \| …` | 1 |
| `let x = T \| where A; x \| …` | 1 (follow the `let`) – each use of `x` with extra filters is its own leg (`A and B`, `A and C`); if `x` is used anywhere without extra filters, leg = `A` |
| `union T, Other` / `union (T \| where A), (T \| where B)` | one per T operand |
| `union isfuzzy=true T*`, `union withsource=…` wildcards matching T | one leg, filters after the union apply only if the column exists in T |
| `A \| join (T \| where B) on …` | the T side: `B`; if left side is also T: separate leg with its own filters |
| `… \| where X in ((T \| where B \| project X))` | subquery leg: `B` |
| `lookup (T \| …)` | leg as for join |
| `materialize(T \| where A)` | leg with `A` |
| Function / parser call that reads T (`_Im_Authentication`, `CiscoASA`, …) | resolve body (see §6) → legs inside body |
| `search` / `find` without table scope | leg on T with `true` → whole table – REPORT |
| No reference to T | query irrelevant for this table – skip (list in report) |

Case: Sentinel table names are case-sensitive in KQL (`Syslog`, not `syslog`), but match
case-insensitively when scanning to be safe and flag oddities.

## 2. Walk the pipeline of a leg

Start at the table reference, move down operator by operator, keep a set of collected conjuncts
and a map of *derived columns* (`name → expression over source columns`).

| Operator | Action |
|---|---|
| `where E` | split E on top-level `and`; translate each conjunct (§3); keep translatable ones |
| `extend x = expr` | if expr only uses source columns / supported fns → record `x := expr` for inlining |
| `project`, `project-away`, `project-rename`, `project-reorder` | track renames (`new = old`) in derived map; no row effect |
| `parse c with … x …` / `parse-kv` / `extract(...)` | record `x` as *parsed from c* (§4) |
| `take`, `limit`, `top N`, `sort`, `order`, `sample`, `serialize` | treat as barrier – STOP collecting (filters after a `take`/`top` change *which* rows were picked; stopping is broader, therefore safe) |
| `distinct`, `summarize`, `make-series`, `top-nested`, `mv-expand`, `mv-apply`, `evaluate`, `join` result, `union` result, `scan`, `as` | **barrier** – stop; later `where` refers to aggregated/expanded data |
| `invoke f()` | resolve f; else barrier |

Exception for post-`summarize` filters: filters on **group-by keys** that are plain source
columns (`summarize count() by HostName | where HostName startswith "web"`) can be pulled back up
– same rows. Filters on aggregates (`where count_ > 10`) never.

After a `join` / `lookup` / `union`, **every** filter is ignored – even one that only uses
source-looking columns (e.g. `where AddTime between (TimeGenerated .. TimeGenerated + 10m)`
compares columns from different legs). No pull-back exception for joins.

Derived columns from `tolower()`/`toupper()` compared with a case-insensitive operator
(`startswith`, `has`, `contains`, `=~`, `in~`, their `!` forms): drop the wrapper –
`tolower(HostName) !startswith "lab-"` → `HostName !startswith "lab-"` (exact, cheaper).
Keep the wrapper for case-sensitive operators (`==`, `in`, `_cs`).

## 3. Translate a conjunct

1. **Time filters → drop silently (not a widening).** Anything only on `TimeGenerated`,
   `EventTime`, `ago()`, `now()`, `{TimeRange}`, `startofday` etc. Lookback is irrelevant for routing.
2. **Inline** `let` scalars / literal lists / `dynamic([...])` and derived columns from §2.
3. **Resolve columns**: every referenced column must be a source column of T after inlining.
   Unknown column → drop conjunct (widen) and report.
4. **Rewrite** unsupported operators/functions using `transformkql-support.md` §3.
5. Anything still unsupported (other tables, watchlists without values, `toscalar`, aggregates,
   workbook user parameters) → drop conjunct, report.

Keep the original operator's case sensitivity (`has` stays case-insensitive, `==` stays
case-sensitive). Do not "improve" detections.

## 4. Parsed / extracted columns

Detections on Syslog often do
`Syslog | parse SyslogMessage with * "user=" User " " * | where User == "root"`.

Options, in order of preference:
1. **Literal anchor → `contains`:** use the literal fragments of the parse pattern and the
   compared value: `SyslogMessage contains "user=root"` is NOT safe if separators can vary;
   safe broad form: `SyslogMessage contains "user=" and SyslogMessage contains "root"`
   (case: `==` is case-sensitive, so `contains_cs "root"` is exact-or-broader; `contains` is
   broader – both OK).
2. **Regex** – only if the original already is a regex (`extract(@"…", 1, SyslogMessage)`):
   `SyslogMessage matches regex @"…"` (unanchored match is broader than a full parse → OK).
3. Otherwise drop conjunct (widen).

Anchors: the literal fragments of the parse pattern (`"COMMAND="`) must be present whenever the
parsed column is non-empty, so keeping `SyslogMessage contains "<anchor>"` as an extra conjunct
is always sound – **keep it** (it narrows the leg without losing rows). Translate each filter on
the parsed column term by term and keep its boolean structure:
`Command has "chmod" or Command has "chown"` →
`SyslogMessage contains "COMMAND=" and (SyslogMessage contains "chmod" or SyslogMessage contains "chown")`.

A plain `parse` without later filter on the parsed column → no conjunct at all.
Note: rows where `parse` does not match still flow on with empty columns – a filter
`isnotempty(User)` translates to "the parse pattern's literals are present" (option 1).

## 5. Workbooks

- Only query items (item `type: 3`) and query-based parameters matter – the latter are entries
  in `content.parameters[]` of a parameters item (item `type: 9`); each parameter has its own
  `type` (2 = dropdown, …) and a `query`. Text/links/metrics items ignored.
- Time params (`{TimeRange}`, `{TimeRange:start}`, `{TimeRange:grain}`) → drop.
- Other `{Param}` tokens in a filter (e.g. `where Computer in ({Hosts})`) → the user may pick any
  value → drop conjunct (widen) unless the param has a fixed `jsonData` list → use that list.
- Conditional visibility / multiple queries per item: each query is its own Q.
- **Parameter enumeration queries** (parameter `query`, e.g. `Syslog | distinct Computer` to fill a
  dropdown) yield `P_i = true`. They only fill a picklist – missing values degrade UX, not
  detections. Do NOT silently include or exclude: list them and ask the user (default
  recommendation: exclude, note in report).
- `crossComponentResources` pointing to another workspace → out of scope, report.

## 6. Functions, parsers, watchlists (offline mode)

1. Collect all unresolved identifiers that are called like functions / tables and are not T.
2. kql-validator available → `get_kql_function` / `search_kql_schema` to learn whether it is a
   known catalog function (e.g. ASIM `_Im_*`) and its signature. Signatures don't give the
   body; still need the body to derive filters.
3. Ask the user ONCE, batched (SKILL.md step 4): per function/parser **provide body** |
   **widen** | **exclude**; per watchlist **provide values** | **widen**.
4. Body provided → inline it (respect parameters) and continue with §1.
   Widen → the leg is `true` if the function plausibly reads T (name/description suggests
   Syslog, or ASIM schema backed by Syslog); report as widening. Watchlist conjuncts → drop.
   Exclude → query contributes nothing to P; report under "Excluded by user decision" with the
   concrete risk (which detections may miss data).

## 7. Combine and simplify P

1. Remove legs equal to `true`? No – a `true` leg makes `P = true` (whole table to Analytics).
   Report it at the top of the report, list which queries caused it, and ask whether to proceed
   or to refine (user can provide narrower intent, e.g. the function body).
2. De-duplicate identical legs; drop a leg subsumed by a broader one only when subsumption is
   obvious (same column, `A` implies `B` syntactically: `c == "x"` ⊂ `c in ("x","y")`,
   `c startswith "sshd"` ⊂ `c startswith "ssh"`).
3. Merge `c == "a" or c == "b"` and `in` lists on the same column/operator family – also across
   queries (single-atom legs `ProcessName == "cron"` from Q1 and `ProcessName == "useradd"` from
   Q2 → `ProcessName in ("cron","useradd")`). Only same case semantics (`==`/`in` together,
   `=~` separately).
4. Order legs by column for readability; one leg per line in the report, single line in DCR.

## 8. Worked examples (T = Syslog)

| Query (abridged) | P_i | Notes |
|---|---|---|
| `Syslog \| where TimeGenerated > ago(1h) \| where ProcessName =~ "sshd" and SyslogMessage has "Failed password" \| summarize count() by HostIP \| where count_ > 5` | `ProcessName =~ "sshd" and SyslogMessage has "Failed password"` | time dropped, post-summarize filter on aggregate ignored |
| `let procs = dynamic(["sudo","su"]); Syslog \| where ProcessName in~ (procs)` | `(ProcessName =~ "sudo" or ProcessName =~ "su")` | let inlined, `in~` rewritten (short list → `=~` chain) |
| `Syslog \| where SyslogMessage has_any ("useradd","userdel")` | `(SyslogMessage has "useradd" or SyslogMessage has "userdel")` | |
| `Syslog \| where Facility == "auth" \| join (Syslog \| where ProcessName == "sudo") on HostName` | `Facility == "auth" or ProcessName == "sudo"` | two legs |
| `Syslog \| where not(SeverityLevel in ("info","debug"))` | `SeverityLevel !in ("info","debug")` | not() rewritten |
| `Syslog \| parse SyslogMessage with * "COMMAND=" Cmd \| where Cmd has "chmod"` | `SyslogMessage contains "COMMAND=" and SyslogMessage contains "chmod"` | parsed col (broader) |
| `Syslog \| where HostName in ((_GetWatchlist('Crit') \| project Host))` | `true` (widening) unless user gives values | ask user |
| `Syslog \| summarize count() by Computer` (workbook) | `true` | whole table – report loudly |
| `SecurityEvent \| where EventID == 4625` | n/a | does not touch Syslog – skipped |
