# Input formats

`scripts/extract_queries.py` handles all of these. This file documents where queries live, for
cases the script misses (report them, then extract by hand).

## Analytics rules (ANRs)

### ARM / Sentinel portal export
Portal "Export" produces an ARM template:
```json
{ "resources": [ {
    "type": "Microsoft.OperationalInsights/workspaces/providers/alertRules",
    "kind": "Scheduled",            // or "NRT"; "Fusion"/"MicrosoftSecurityIncidentCreation"/"MLBehaviorAnalytics" have no query
    "properties": { "displayName": "...", "enabled": true, "query": "Syslog | where ..." }
} ] }
```
- `type` variants: `Microsoft.SecurityInsights/alertRules`,
  `Microsoft.OperationalInsights/workspaces/providers/alertRules`.
- Content Hub / template exports: `Microsoft.SecurityInsights/alertRuleTemplates`, or inside
  `Microsoft.OperationalInsights/workspaces/providers/contentTemplates` →
  `properties.mainTemplate.resources[]` (nested ARM) – recurse.
- REST `GET .../alertRules` output: `{ "value": [ { "kind", "properties": {...} } ] }`.
- `properties.query` may contain ARM expressions only if hand-written (`[concat(...)]`) – flag.

### Raw KQL
`.kql` / `.txt` files: whole file = one query. Name = file name.
YAML (Sentinel GitHub repo format): `query: |` block, `name:`, `kind:` – read with the script
(simple YAML block-scalar parser, no PyYAML dependency).

## Workbooks

### ARM export / gallery template
```json
{ "type": "Microsoft.Insights/workbooks",
  "properties": { "displayName": "...", "serializedData": "{\"version\":\"Notebook/1.0\",\"items\":[...]}" } }
```
`serializedData` is a JSON **string** → parse again. Gallery template JSON (Advanced Editor
"Gallery Template") is the inner object directly: `{ "version": "Notebook/1.0", "items": [...] }`.

### Items
| `type` | Meaning | Query location |
|---|---|---|
| 1 | Text | – |
| 3 | Query | `content.query`, `content.queryType` (0 = Logs/KQL; others ignored), `content.crossComponentResources` |
| 9 | Parameters | `content.parameters[].query` (type 2 dropdown etc.); fixed values in `jsonData` |
| 10 | Metrics | – |
| 11 | Links/tabs | – |
| 12 | Group | `content.items[]` – recurse |

Items may also hold `conditionalVisibility` – irrelevant for routing (all queries count).
Parameter tokens: `{Name}`, `{Name:label}`, `{Name:start}`, `{TimeRange}` …

## Hunting queries / saved searches (optional)
`Microsoft.OperationalInsights/workspaces/savedSearches`: `properties.query`,
`properties.category`, `properties.functionAlias` (if set → this is a **function/parser body**,
use for §6 resolution in extraction-rules, not as a query).
