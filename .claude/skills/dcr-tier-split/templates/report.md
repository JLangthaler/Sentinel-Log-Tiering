# Tier split – `<Table>` – <YYYY-MM-DD>

## Summary
| Item | Value |
|---|---|
| Target table / stream | `<Table>` / `Microsoft-<Table>` |
| Data Lake table | `Custom-<Name>_CL` (from bicepparam `customTableName`; renamed: yes/no) |
| Syslog + CEF on same connector | yes (CEF clause in both Syslog flows) / no / n/a |
| G mode | drop / analytics-exclude / mixed / none |
| Inputs | <paths> |
| Queries extracted (script count; resources without query listed under Skipped) | n |
| … reading the table (directly or via parser) | n |
| … contributing to P (after exclusions) / legs | n / n |
| Disabled rules included | n |
| Widenings | n (see below) |
| `P` = whole table? | no / **YES – nothing goes to Data Lake** |
| Validation | kql-validator: valid / unvalidated (reason) |
| Transform length (Analytics / Data Lake) | n / n chars |

## Global filter G
`<G or "none">` – source: <existing bicepparam / user>

## Changes vs current bicepparam
| Item | Before | After |
|---|---|---|
| G behaviour | e.g. Analytics only (= analytics-exclude) | e.g. drop (both flows) – rows failing G no longer ingested |
| Replaced routing clauses | e.g. `HostName !startswith "fw-"` / `HostName startswith "fw-"` | P |
| `customTableName` | | |

## Final transforms

**Analytics** (`<analyticsParam>`):
```kusto
<transform 1>
```

**Data Lake** (`<dataLakeParam>`):
```kusto
<transform 2>
```

**P (readable, one leg per line):**
```kusto
   (<leg 1>)
or (<leg 2>)
```

## Per-query derivation
| # | Query | Source | Legs | P_i | Rewrites | Widenings |
|---|---|---|---|---|---|---|
| 1 | <name> | rule/workbook | 1 | `<P_i>` | `has_any`→`or has` | – |

## Widenings (broader than strictly needed)
| Query | Dropped / broadened | Reason | How to tighten |
|---|---|---|---|
| <name> | `HostName in (_GetWatchlist('X'))` | watchlist values unknown | provide watchlist export |

## Excluded by user decision (coverage risk!)
| Query | Decision | Risk |
|---|---|---|
| <name> | exclude parser `_Im_X` | detections using it may miss <Table> data routed to Data Lake |

## Skipped queries
| Query | Reason |
|---|---|
| <name> | does not reference `<Table>` |
| <name> | no query (kind=Fusion) |

## Input query validation
| Query | Result | Diagnostics (ruleId) |
|---|---|---|
| <name> | valid / invalid / not run | |

## Unsupported constructs found (and how handled)
| Construct | Count | Handling |
|---|---|---|

## Validation diagnostics
<validator output summary, warnings left>

## Coverage checks (run in Log Analytics)
### Per query – expected 0 rows
```kusto
// <query name>
<query with <Table> replaced by (<Table> | where iif(<P>, false, true))>
```

### G check (mode drop only) – expected 0 rows
```kusto
<query with <Table> replaced by (<Table> | where iif(<G>, false, true))>
```

### Volume split (last 7 days)
```kusto
<volume query>
```

## bicepparam change
```diff
- param <analyticsParam> = '<old>'
+ param <analyticsParam> = '<new>'
- param <dataLakeParam> = '<old>'
+ param <dataLakeParam> = '<new>'
```
Source: `<source bicepparam>` · Written: `output/<new bicepparam>` / not written · Compiled: yes (az / standalone bicep) / not compiled
