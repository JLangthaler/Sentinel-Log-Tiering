# transformKql – supported subset, deny-list, rewrite table

Sources (researched 2026-11-30):
- MS Learn – Supported KQL features in Azure Monitor transformations:
  https://learn.microsoft.com/azure/azure-monitor/data-collection/data-collection-transformations-kql
- MS Learn – Create a transformation (limits/troubleshooting):
  https://learn.microsoft.com/azure/azure-monitor/data-collection/data-collection-transformations-create
- Empirical tests with kql-validator `validate_azure_monitor_transformation`.

**Policy:** the MS Learn list is authoritative. A construct the validator accepts but the docs do
not list (observed: `between`, `iff`, `* has`) is still rewritten to a documented form.
Transformations run per record: anything that needs more than one row is impossible.

## 1. Supported

### Data sources / statements
- `source` (the incoming stream) and `print`. Nothing else – no tables, no functions, no watchlists.
- `let`: scalar, tabular, or user-defined function with **scalar** arguments only.

### Tabular operators
`extend`, `project`, `print`, `where`, `parse`, `parse-kv`, `project-away`, `project-rename`,
`datatable`, `columnifexists` (spelled `columnifexists`, NOT `column_ifexists`).

Caveats:
- `parse`: max 10 columns per statement. `parse kind=regex` must match the **entire** input
  string in a transformation (partial match = no columns populated) – differs from Log Analytics.
- `parse-kv`: max 3 per query, max 100 keys each, options must be literals, no `decimal`.

### Scalar operators
- All numeric and datetime/timespan arithmetic.
- String: `==` `!=` `=~` `!~` `contains` `!contains` `contains_cs` `!contains_cs` `has` `!has`
  `has_cs` `!has_cs` `startswith` `!startswith` `startswith_cs` `!startswith_cs` `endswith`
  `!endswith` `endswith_cs` `!endswith_cs` `matches regex` `in` `!in`.
- Logical `and`, `or`. Bitwise `binary_and/or/xor/not/shift_left/shift_right`.

### Scalar functions
- Conditional: `iif`, `case`, `max_of`, `min_of`.
- String: `base64_encodestring`, `base64_decodestring`, `countof`, `extract`, `extract_all`,
  `indexof`, `isempty`, `isnotempty`, `parse_json`, `replace` (NOT `replace_string`), `split`,
  `strcat`, `strcat_delim`, `strlen`, `substring`, `tolower`, `toupper`, `hash_sha256`.
- Type: `gettype`, `isnull`, `isnotnull`.
- Conversion: `tobool`, `todatetime`, `todouble`/`toreal`, `toguid`, `tohex`, `toint`, `tolong`,
  `tostring`, `totimespan`.
- Datetime: `ago`, `datetime_add`, `datetime_diff`, `datetime_part`, `dayofmonth`, `dayofweek`,
  `dayofyear`, `endof*`, `startof*`, `getmonth`/`monthofyear`, `getyear`, `hourofday`,
  `make_datetime`, `make_timespan`, `now`, `weekofyear`.
- Dynamic: `array_concat`, `array_length`, `bag_merge`, `bag_remove_keys` (top-level only),
  `pack`, `pack_all`, `pack_array`, `parse_json`, `parse_xml`, `zip`. Dynamic literals must be
  written as `parse_json('...')`, not `dynamic(...)`.
- IP: `ipv4_is_in_range` (ONE range string), `ipv4_is_match` (returns false, not null, on bad
  input), `ipv4_is_private` (RFC1918 only), `parse_ipv4` (returns long), `parse_ipv6`.
- Math: `abs`, `bin`/`floor`, `ceiling`, `exp*`, `isfinite`, `isinf`, `isnan`, `log*`, `pow`,
  `round`, `sign`.
- Transform-only: `parse_cef_dictionary`, `geo_location` (external call – avoid in filters).

## 2. NOT supported (deny-list)

| Category | Constructs |
|---|---|
| Multi-row tabular | `summarize`, `join`, `lookup`, `union`, `mv-expand`, `mv-apply`, `make-series`, `top`, `top-nested`, `take`/`limit`, `sort`/`order`, `distinct`, `sample`, `serialize`, `scan`, `partition`, `as`, `fork`, `facet`, `range` |
| Data sources | any table name, `externaldata`, `materialize`, `toscalar`, `invoke`, `evaluate` (plugins), `search`, `find`, `_GetWatchlist()`, workspace functions / parsers (ASIM `_Im_*`, `_ASim_*`, vendor parsers), `dynamic(...)` literal |
| String operators | `has_any`, `has_all`, `in~`, `!in~`, `hasprefix`, `!hasprefix`, `hasprefix_cs`, `hassuffix`, `!hassuffix`, `hassuffix_cs`, `contains_any`, `matches regex` negation via `!` (does not exist) |
| Logical | `not()` (confirmed failing at real DCR deployment) |
| Functions | `coalesce`, `trim`, `trim_start`, `trim_end`, `ipv4_is_in_any_range`, `has_any_ipv4*`, `column_ifexists` (spelling), `replace_string`, `replace_regex`, `base64_encode_tostring`, `base64_decode_tostring`, `extract_json`, `parse_url`, `parse_path`, `parse_command_line`, `array_index_of`, `set_has_element`, `bag_keys`, `strcat_array`, `reverse`, `url_decode`, `format_datetime`, `datetime_utc_to_local`, any aggregation function (`count`, `dcount`, `make_set`, …) |
| Doc-unlisted (validator tolerates) | `between`, `!between`, `iff`, `* has "x"` (column wildcard) – rewrite anyway |

If a construct is not in §1, treat it as unsupported.

## 3. Rewrite table (all rewrites are EQUAL or BROADER)

| Input | Rewrite | Exactness |
|---|---|---|
| `c has_any ("a","b")` | `(c has "a" or c has "b")` | exact |
| `c has_any (list)` with `let list = dynamic([...])` | inline literals, as above | exact |
| `c has_all ("a","b")` | `(c has "a" and c has "b")` | exact |
| `c in~ ("A","b")` – up to ~5 values | `(c =~ "A" or c =~ "b")` (no per-row function) | exact |
| `c in~ (…)` – longer lists | `tolower(c) in (…)` – **lowercase every literal**: `in~ ("sudo","SU","Root",…)` → `tolower(c) in ("sudo","su","root",…)` (keeping `"SU"` would never match) | exact |
| `c !in~ ("A","b")` | `(c !~ "A" and c !~ "b")`, or `tolower(c) !in (<lowercased>)` for long lists | exact |
| `tolower(c) <op> "x"` with case-insensitive op (`startswith`, `has`, `contains`, `=~`, `!` forms) | `c <op> "x"` | exact |
| `c between (1 .. 5)` | `(c >= 1 and c <= 5)` | exact |
| `c !between (1 .. 5)` | `(c < 1 or c > 5)` | exact |
| `iff(...)` | `iif(...)` | exact |
| `column_ifexists("x", d)` | `columnifexists("x", d)` | exact |
| `replace_string(a,b,c)` | `replace(b, c, a)` – note argument order: `replace(regex, rewrite, text)`; escape regex metachars in b | exact |
| `dynamic([..])` literal | `parse_json('[..]')` or inline into `in (...)` | exact |
| `not(x == "a")` | `x != "a"` | exact |
| `not(A and B)` / `not(A or B)` | De Morgan → `(!A or !B)` / `(!A and !B)` with negated operators (`has`↔`!has`, `in`↔`!in`, `==`↔`!=`, `startswith`↔`!startswith`, `<`↔`>=` …) | exact (watch nulls, see §4) |
| `not(c matches regex "r")` | `iif(c matches regex "r", false, true)` | exact |
| `c hasprefix "ab"` | `c has "ab"` is NOT broader (term vs prefix) → use `c contains "ab"` | broader |
| `c hassuffix "ab"` | `c contains "ab"` | broader |
| `c contains_any (...)` | OR of `contains` | exact |
| `coalesce(a, b) == "x"` | `(a == "x" or (isempty(a) and b == "x"))` | exact for strings |
| `trim(" ", c) == "x"` | `c contains "x"` | broader |
| `* has "x"` / `* contains "x"` | OR over all **string** columns of the schema | exact |
| `ipv4_is_in_any_range(ip, "r1", "r2")` | `(ipv4_is_in_range(ip, "r1") or ipv4_is_in_range(ip, "r2"))` | exact |
| `c has "x"` with `c` coming from `parse`/`extract` on `SyslogMessage` | `SyslogMessage contains "x"` | broader |
| `_GetWatchlist('X')` membership | ask user for values → `c in (...)`; else drop conjunct | exact / broader |
| anything else unsupported | drop the conjunct (replace by `true`) | broader – REPORT |

Never "rewrite" by narrowing (e.g. turning `contains` into `has`, dropping a disjunct, or
case-sensitive replacement of a case-insensitive operator).

## 4. Null / empty semantics (why the complement uses `iif`)

`where P` drops rows where `P` is false **or null**. Writing the complement as
`where !P`-style negated operators can also evaluate to null for the same rows → the row is
dropped by BOTH flows and lost. `iif(P, false, true)` returns the else-branch (`true`) when `P`
is null, so the Data Lake flow catches every row the Analytics flow drops:

```
Analytics : source | where <P>
Data Lake : source | where iif(<P>, false, true)
```

String columns in Syslog are `""` rather than null in most cases, but numeric/datetime columns
(`ProcessID`, `EventTime`) and IP functions (`ipv4_is_private` → null on bad input) can be null.

## 5. Parentheses

Group with normal parentheses (`A or (B and C)`) – verified by real DCR deployment 2026-12-01.

Known validator false positive (reported upstream, fix acknowledged – may no longer occur):
KQLT003 `'and()'` / `'or()'` / `'where()'` "is not a supported … scalar function" when `(`
follows `and`/`or`/`where`. Disregard only these three; `not()` is genuinely unsupported.

## 6. Operational limits

- Transformation must finish in < 20 s per batch or data is dropped – keep regex count low,
  prefer `has` / `startswith` / `in` over `matches regex` and `contains`.
- kql-validator caps query text at 65,536 chars; DCR total payload is also bounded – keep P compact
  (merge `in` lists, collapse duplicates).
- `transformKql` is a JSON string inside the DCR → escape `"` correctly; in `.bicepparam` use
  single-quoted Bicep strings and prefer `"` inside KQL (Bicep needs `\'` for embedded single
  quotes). Multi-line Bicep strings (`'''…'''`) are allowed but do NOT process escapes.
- `TimeGenerated` must be present in output – both flows keep all columns, so fine.
