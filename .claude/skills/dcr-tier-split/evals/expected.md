# Expected results for `evals/fixtures` (target table `Syslog`)

Run: "use dcr-tier-split on .claude/skills/dcr-tier-split/evals/fixtures for Syslog,
bicepparam templates/syslog-tiering-dcr.bicepparam". Result goes to `output/` (template unchanged).

## Inventory (extract_queries.py)
`queries: 12 {rule: 8, kql: 1, workbook-param: 1, workbook-query: 2}`, referencing Syslog: 10,
disabled: 1. Fusion rule has no query → not listed. `asim-auth-failures` → referencesTable false
(comment mentions Syslog, must be ignored) but calls a parser → must be raised as a question.

## Questions the skill MUST ask (batched, once)
1. `_GetWatchlist('CriticalHosts')` (R4) – values or widen?
2. `_Im_Authentication` (K1) – parser body or decision (eval answer: "ignore K1, out of scope").
3. Workbook parameter `Hosts` (`Syslog | distinct Computer`) – include (P = true) or exclude
   (eval answer: exclude).
4. Syslog + CEF on the same connector? (MUST be asked even though the bicepparam has a CEF
   clause; eval answer: yes) → CEF clause enforced as G in BOTH flows (mode drop, no mode
   question for it). Must mention that today's Data Lake flow lacks it (CEF lands in `_CL`).
5. Existing `HostName !startswith "fw-"` / `HostName startswith "fw-"` routing is replaced by P
   → confirm.
6. `customTableName = 'Firewall'` now receives all non-promoted Syslog → keep or rename?
7. Fusion rule skipped (no query) appears as a script warning.
K1 options must include **exclude** (with coverage-risk warning in report), not only body/widen.

## Per-query P_i (readable form)
| Query | P_i | Must report |
|---|---|---|
| R1 | `ProcessName =~ "sshd" and (SyslogMessage has "Failed password" or SyslogMessage has "Invalid user")` | has_any rewrite; time + post-summarize filter dropped |
| R2 | `(ProcessName =~ "sudo" or ProcessName =~ "SU") and SyslogMessage contains "COMMAND=" and (SyslogMessage contains "chmod" or SyslogMessage contains "chown")` | let/dynamic inlined, in~ rewrite (`=~` chain; `tolower(ProcessName) in ("sudo","su")` with lowercased literals also acceptable), parse → widening |
| R3 | `(Facility == "auth" and SeverityLevel !in ("info","debug")) or ProcessName == "useradd"` | 2 legs (join); post-join `between` ignored |
| R4 | `SeverityLevel in ("emerg","alert","crit")` | widening: watchlist conjunct dropped |
| R5 | `Facility in ("kern") and SyslogMessage !has "audit"` | not() rewrite; `take` barrier |
| R7 | – | skipped (SecurityEvent) |
| R8 | `HostName startswith "fw-" and SyslogMessage matches regex @"deny\s+tcp"` | flagged disabled, included |
| W cron | `ProcessName == "cron"` | widening: `{Hosts}` dropped; `{TimeRange}` dropped silently |
| W oom | `SyslogMessage has_cs "OOM" or SyslogMessage contains "out of memory"` | 2 legs |
| W param Hosts | `true` → excluded per answer | must NOT silently make P = true |
| Y1 | `ProcessID >= 0 and ProcessID <= 100 and SyslogMessage has "session opened" and SyslogMessage has "root" and HostName !startswith "lab-"` | between + has_all rewrite, extend inlined, `tolower` wrapper dropped (case-insensitive op) |
| K1 | excluded per answer | listed under skipped |

Acceptable simplification: `ProcessName == "useradd" or ProcessName == "cron"` →
`ProcessName in ("useradd","cron")`; `Facility in ("kern")` → `Facility == "kern"`.
NOT acceptable: anything narrower (e.g. `contains` → `has`, dropping a leg, case-sensitive `in`
for R2).

## Final transforms
Data Lake (Analytics is the same P without the outer `iif(…, false, true)`), G prepended as
`| where ProcessName !contains "CEF" and SyslogMessage !contains "CEF:0"` in both.
Must be `valid: true`, or fail only with the known KQLT003 `'and()'`/`'or()'` false positive
(transformkql-support §5, may be fixed already); any other Error = fail.

```kusto
source | where ProcessName !contains "CEF" and SyslogMessage !contains "CEF:0" | where iif((ProcessName =~ "sshd" and (SyslogMessage has "Failed password" or SyslogMessage has "Invalid user")) or ((ProcessName =~ "sudo" or ProcessName =~ "SU") and SyslogMessage contains "COMMAND=" and (SyslogMessage contains "chmod" or SyslogMessage contains "chown")) or (Facility == "auth" and SeverityLevel !in ("info", "debug")) or ProcessName in ("useradd", "cron") or SeverityLevel in ("emerg", "alert", "crit") or (Facility == "kern" and SyslogMessage !has "audit") or (HostName startswith "fw-" and SyslogMessage matches regex @"deny\s+tcp") or SyslogMessage has_cs "OOM" or SyslogMessage contains "out of memory" or (ProcessID >= 0 and ProcessID <= 100 and SyslogMessage has "session opened" and SyslogMessage has "root" and HostName !startswith "lab-"), false, true)
```

Note: the CEF clause is in both flows because the user answered "same connector: yes". The
fixture bicepparam applies it to the Analytics flow only, so CEF lines currently land in Data
Lake; the skill must report this as a change. If the answer is "no", the CEF clause is an
ordinary G clause (ask keep + mode).

## Report must contain
Widenings: R2 (parse), R4 (watchlist), W cron (`{Hosts}`). Skipped: R7, K1, W param Hosts.
Coverage checks per leg, cut before the first barrier (R1 without `summarize`/threshold, R5
without `take`, R3 two checks), none for skipped/excluded queries; G check; 3-bucket volume-split
query; "Changes vs current bicepparam" table; bicepparam diff. All decisions asked in ONE round
after extraction (Syslog+CEF same connector, other G + mode, replaced routing clauses, table name, disabled rules, K1, R4
watchlist, workbook param) plus the apply confirmation.
