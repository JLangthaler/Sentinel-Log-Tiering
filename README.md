# Sentinel Log Tiering IaC

Split one Microsoft Sentinel table between the **Analytics tier** and the **Data Lake tier** at
ingestion time, using a data collection rule (DCR) with multiple `dataFlows`.

## Approach

```
                 ┌──────────────────────────────────────┐
 Syslog / CEF ──►│ DCR (Microsoft-Syslog or             │
 via AMA         │      Microsoft-CommonSecurityLog)    │
                 │                                      │
                 │ dataFlow 1: transformKql ────────────┼──► Syslog / CommonSecurityLog  (Analytics)
                 │ dataFlow 2: transformKql ────────────┼──► <Name>_CL                  (Data Lake / Auxiliary)
                 │ dataFlow n: ...                      │
                 └──────────────────────────────────────┘
```

- The **built-in table stays in Analytics**. Analytics rules, workbooks and Content Hub content
  keep working unchanged on the data they need.
- Everything else goes to one or more **custom `_CL` tables on the Auxiliary (Data Lake) plan**.
  They have the same schema as the built-in table, so existing queries work by swapping the table name.
- The `transformKql` filters of the flows should be **complementary**. Otherwise rows are ingested
  into both tiers, or into neither.

## What's in the repo

| Path | Purpose |
|---|---|
| `templates/syslog-datalake-table.bicep` / `.bicepparam` | Custom table cloning the `Syslog` schema (Auxiliary plan by default). Deploy once per Data Lake table. |
| `templates/syslog-tiering-dcr.bicep` / `.bicepparam` | Syslog DCR: one flow to `Syslog` (Analytics) plus one flow per Data Lake table. |
| `templates/cef-datalake-table.bicep` / `.bicepparam` | Custom table cloning the `CommonSecurityLog` schema. |
| `templates/cef-tiering-dcr.bicep` / `.bicepparam` | CEF DCR: one flow to `CommonSecurityLog` (Analytics) plus one flow per Data Lake table. |
| `templates/modules/linux-syslog-transport-dcr.bicep` | DCR resource shared by both DCR templates (places the DCR in the workspace's region). |
| `.claude/skills/dcr-tier-split/` | Claude Code skill that derives both `transformKql` filters from your analytics rules and workbooks. |
| `output/` | Everything the skill generates: reports and ready-to-deploy `.bicepparam` files. Empty in a fresh clone. |

## Deploy

### 1. Update the parameter files

All filters and table names in the `templates/*.bicepparam` files are **examples**. Edit them
directly, or let the skill generate a tailored copy in `output/` (see below).

| File | Parameters |
|---|---|
| `*-datalake-table.bicepparam` | `workspaceName`; `tableName` (without `_CL`, the template appends it); `plan` (default `Auxiliary`); `totalRetentionInDays` (Data Lake: 30–730 or yearly steps up to 4383) |
| `*-tiering-dcr.bicepparam` | `dcrName`; `workspaceResourceId` (`<subscription-id>`, `<resource-group>`, `<workspace-name>`); `facilityNames` and `logLevels` (each level listed explicitly, no "minimum level"); `customTableName` (same name as the table above) |
| `syslog-tiering-dcr.bicepparam` | `syslogTransformKql` (Analytics) and `customTableTransformKql` (Data Lake) |
| `cef-tiering-dcr.bicepparam` | `cefTransformKql` (Analytics) and `customTableTransformKql` (Data Lake) |

Notes:
- **More than one Data Lake table:**
  1. **Table:** use the same table template once per table, each with its own parameter file.
     Copy the `.bicepparam` (e.g. `syslog-datalake-table-vpn.bicepparam`), change `tableName`
     (and retention if needed), and deploy it with the command below. Keeping one parameter
     file per table keeps every table reproducible; the template itself stays unchanged.
  2. **DCR:** the DCR template contains one Data Lake flow by default. For each additional
     table, append an entry `{ tableName, transformKql }` to the `dataLakeFlows` variable in
     `*-tiering-dcr.bicep`. The template turns each entry into one entry in the DCR's
     `dataFlows`. Then redeploy the DCR with the same `dcrName`, which updates it in place.
  3. **Analytics filter:** adjust it so the new table's rows don't also stay in Analytics.
- **Syslog and CEF on the same forwarder:** the Syslog stream also ingests CEF messages. Keep the
  facilities of the two DCRs disjoint, or exclude CEF in **both** Syslog transforms with
  `ProcessName !contains "CEF" and SyslogMessage !contains "CEF:0"`. The CEF stream drops
  non-CEF messages on its own.
- **Exact complement:** write the Analytics filter as `source | where <P>` and the Data Lake filter
  as `source | where iif(<P>, false, true)`. This is null-safe and avoids `not()`, which DCR
  transformations don't support.

### 2. Deploy

Deploy to the workspace's resource group. **The custom table must exist before the DCR**,
otherwise DCR validation fails (`InvalidOutputTable`).

```bash
# Syslog
az deployment group create -g <rg> -f templates/syslog-datalake-table.bicep -p templates/syslog-datalake-table.bicepparam
az deployment group create -g <rg> -f templates/syslog-tiering-dcr.bicep   -p templates/syslog-tiering-dcr.bicepparam

# CEF
az deployment group create -g <rg> -f templates/cef-datalake-table.bicep -p templates/cef-datalake-table.bicepparam
az deployment group create -g <rg> -f templates/cef-tiering-dcr.bicep   -p templates/cef-tiering-dcr.bicepparam

# DCR with a bicepparam generated by the skill (its `using` line points at the template)
az deployment group create -g <rg> -p output/syslog-tiering-dcr-<date>.bicepparam
```

Not included: the DCR association to the forwarder VM / Arc machine.

## Skill: `dcr-tier-split`

Finding out *which* rows must stay in Analytics is the hard part. The skill derives this from the
KQL of your analytics rules and workbooks, which need their data in Analytics.

**Input:** analytics rule and workbook exports (ARM JSON, Sentinel YAML, `.kql`, pasted KQL), the
target table, and optionally the bicepparam to start from (default: the example in `templates/`).

**What it does**, for one table per run:
1. Extracts all queries from the exports and lists the ones that read the target table. This
   includes queries that go through ASIM parsers, watchlists and workbook parameters.
2. Derives the row filter each query needs. Time filters and everything after
   `summarize` / `join` / `take` are dropped. Operators that transformations don't support are
   rewritten (`has_any`, `in~`, `not()`, `between`, …).
3. Combines these into one filter `P` and builds the Analytics transform (`where P`) and the Data
   Lake transform (`where iif(P, false, true)`).
4. Asks all open decisions in one round. Examples: global filters such as the CEF exclusion,
   unresolved functions or watchlists, disabled rules, workbook parameters, the Data Lake table
   name.
5. Validates both transforms (with the kql-validator MCP server, if available).
6. Writes a report to `output/`. It covers every query's filter, where the filter is broader
   than strictly needed, excluded queries, and coverage-check KQL to run in Log Analytics
   (expected: 0 rows). It also includes a volume-split estimate.
7. After confirmation, writes a new bicepparam with both filters to `output/`. The files in
   `templates/` are never changed.

The filter is allowed to be **broader** than needed (more data in Analytics), never **narrower**.
Every widening and every query you choose to exclude is listed in the report.

**Usage:**
```
/dcr-tier-split
```
Or ask in plain words, e.g. *"Derive the Syslog tier split from the analytics rules in
`../sentinel-content/AnalyticsRules`"*.

Supported targets: `Syslog` and `CommonSecurityLog`, with bicepparam update. Other tables (e.g.
`Event`) get a report only, since there is no DCR template for them yet.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `InvalidOutputTable` on DCR deployment | The custom `_CL` table doesn't exist yet. Deploy the table template first. |
| `InvalidWorkspace … is in different location than the Data Collection Rule` | DCR and workspace must share a region. The templates take the region from the workspace automatically; make sure you use the current templates. |
| Transform rejected because of `not()` | DCR transformations don't support `not()`. Use negated operators (`!has`, `!startswith`, `!contains`) or `iif(<P>, false, true)`. |
| `Failed to create directory ~/.net/bicep/<hash> … Error code: 13` | Local Bicep CLI issue, not a template error: `~/.net/bicep` is owned by root (e.g. after `sudo az`). Fix with `sudo chown -R "$(id -un)":staff ~/.net/bicep`, or set `DOTNET_BUNDLE_EXTRACT_BASE_DIR` to a writable folder. |
| Invalid retention on Data Lake table | Allowed: 30–730 days, or yearly steps 1095, 1460, … 4383. |
