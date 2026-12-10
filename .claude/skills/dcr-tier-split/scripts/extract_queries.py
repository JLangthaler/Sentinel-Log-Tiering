#!/usr/bin/env python3
"""Extract KQL queries from Sentinel analytics rule / workbook exports.

Deterministic, stdlib only. Walks files or directories and emits a JSON inventory:

    [{"id", "name", "sourceFile", "sourceType", "kind", "enabled", "query",
      "referencesTable", "workbookParams", "parserCalls", "flags"}]

Supported inputs (see ../references/input-formats.md):
  - ARM templates / portal exports of alert rules (Scheduled, NRT), alert rule templates,
    contentTemplates (nested mainTemplate), REST list output ({"value": [...]})
  - Workbooks: ARM (properties.serializedData) or gallery template ({"version": "Notebook/1.0"})
  - savedSearches (functionAlias set -> sourceType "function": a parser body, not a query)
  - Raw .kql / .txt (whole file = one query)
  - Sentinel GitHub YAML rules (name / kind / query: | block)

Usage:
    python3 -I extract_queries.py <path> [<path> ...] [--table Syslog] [--out queries.json]
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from pathlib import Path

QUERY_EXTS = {".kql", ".txt", ".csl"}
YAML_EXTS = {".yaml", ".yml"}
JSON_EXTS = {".json"}

WB_PARAM_RE = re.compile(r"\{([A-Za-z_][A-Za-z0-9_]*)(?::[A-Za-z]+)?\}")


FULL_LINE_COMMENT_RE = re.compile(r"^\s*//.*$", re.M)
# Parser / function / watchlist calls that may read the target table indirectly.
PARSER_CALL_RE = re.compile(r"(?<![A-Za-z0-9_])(_Im_\w+|_ASim_\w+|_ASIM_\w+|_GetWatchlist|invoke\s+\w+)", re.I)


def _strip_comments(q: str) -> str:
    """Drop full-line // comments (inline comments kept: '//' may appear inside string literals)."""
    return FULL_LINE_COMMENT_RE.sub("", q)


def _id(*parts: str) -> str:
    return hashlib.sha1("\x1f".join(parts).encode()).hexdigest()[:12]


class Inventory:
    def __init__(self, table: str | None):
        self.items: list[dict] = []
        self.seen: set[str] = set()
        self.table_re = (
            re.compile(r"(?<![A-Za-z0-9_])" + re.escape(table) + r"(?![A-Za-z0-9_])", re.I)
            if table
            else None
        )
        self.warnings: list[str] = []

    def add(self, *, name, source_file, source_type, query, kind=None, enabled=None, extra_flags=None):
        if not isinstance(query, str) or not query.strip():
            return
        key = _id(str(source_file), source_type, name or "", query)
        if key in self.seen:
            return
        self.seen.add(key)
        flags = list(extra_flags or [])
        q = query.strip()
        if q.startswith("[") and q.endswith("]"):
            flags.append("arm-expression-query")
        params = sorted(set(WB_PARAM_RE.findall(q))) if source_type.startswith("workbook") else []
        self.items.append(
            {
                "id": key,
                "name": name or "(unnamed)",
                "sourceFile": str(source_file),
                "sourceType": source_type,
                "kind": kind,
                "enabled": enabled,
                "query": query,
                "referencesTable": bool(self.table_re.search(_strip_comments(query))) if self.table_re else None,
                "workbookParams": params,
                "parserCalls": sorted(set(PARSER_CALL_RE.findall(_strip_comments(q)))),
                "flags": flags,
            }
        )


# --------------------------------------------------------------------------- workbooks

def _walk_workbook_items(items, inv: Inventory, src, wb_name, path="items"):
    if not isinstance(items, list):
        return
    for idx, item in enumerate(items):
        if not isinstance(item, dict):
            continue
        itype = item.get("type")
        content = item.get("content") or {}
        label = item.get("name") or content.get("title") or f"{path}[{idx}]"
        if itype == 3:
            qtype = content.get("queryType", 0)
            flags = []
            if content.get("crossComponentResources"):
                flags.append("crossComponentResources")
            if qtype not in (0, None):
                flags.append(f"queryType={qtype}-ignored")
                continue
            inv.add(
                name=f"{wb_name} :: {label}",
                source_file=src,
                source_type="workbook-query",
                query=content.get("query"),
                extra_flags=flags,
            )
        elif itype == 9:
            for p in content.get("parameters") or []:
                if isinstance(p, dict) and p.get("query"):
                    inv.add(
                        name=f"{wb_name} :: param {p.get('name', '?')}",
                        source_file=src,
                        source_type="workbook-param",
                        query=p["query"],
                    )
        # groups (12) and anything else with nested items
        nested = content.get("items") if isinstance(content, dict) else None
        if nested:
            _walk_workbook_items(nested, inv, src, wb_name, f"{path}[{idx}].items")


def _handle_workbook_obj(obj: dict, inv: Inventory, src, wb_name):
    _walk_workbook_items(obj.get("items"), inv, src, wb_name)


# --------------------------------------------------------------------------- json walker

RULE_TYPE_HINTS = ("alertrules", "alertruletemplates")


def _walk_json(node, inv: Inventory, src):
    if isinstance(node, list):
        for x in node:
            _walk_json(x, inv, src)
        return
    if not isinstance(node, dict):
        return

    rtype = str(node.get("type", "")).lower()
    props = node.get("properties") if isinstance(node.get("properties"), dict) else None
    consumed = False  # properties.query already taken -> don't re-detect props as a plain rule

    # Workbook gallery template
    if str(node.get("version", "")).startswith("Notebook/") and isinstance(node.get("items"), list):
        _handle_workbook_obj(node, inv, src, Path(src).stem)
        return

    if props is not None:
        name = props.get("displayName") or props.get("name") or node.get("name")
        # Workbook ARM resource
        sd = props.get("serializedData")
        if isinstance(sd, str):
            try:
                _handle_workbook_obj(json.loads(sd), inv, src, name or Path(src).stem)
            except json.JSONDecodeError:
                inv.warnings.append(f"{src}: serializedData of '{name}' is not valid JSON (ARM expression?)")
        elif isinstance(sd, dict):
            _handle_workbook_obj(sd, inv, src, name or Path(src).stem)

        # Saved search / function
        if "savedsearches" in rtype and props.get("query"):
            consumed = True
            alias = props.get("functionAlias")
            inv.add(
                name=alias or name,
                source_file=src,
                source_type="function" if alias else "savedSearch",
                query=props["query"],
                kind=props.get("category"),
            )
        # Alert rule (any resource with properties.query that is not a saved search)
        elif props.get("query") and isinstance(props.get("query"), str):
            consumed = True
            stype = "rule" if (any(h in rtype for h in RULE_TYPE_HINTS) or node.get("kind")) else "query"
            inv.add(
                name=name,
                source_file=src,
                source_type=stype,
                query=props["query"],
                kind=node.get("kind"),
                enabled=props.get("enabled"),
            )

        # Rule resource without a query (Fusion, ML behavior analytics, MS incident creation, ...)
        if not consumed and (any(h in rtype for h in RULE_TYPE_HINTS) or (node.get("kind") and "alertrule" in rtype)):
            inv.warnings.append(f"{src}: skipped '{name or '?'}' (kind={node.get('kind')}): no query")

    # Plain JSON rule format ({"displayName"/"name", "query"} without properties)
    elif isinstance(node.get("query"), str) and ("displayName" in node or "name" in node or "kind" in node):
        inv.add(
            name=node.get("displayName") or node.get("name"),
            source_file=src,
            source_type="rule",
            query=node["query"],
            kind=node.get("kind"),
            enabled=node.get("enabled"),
        )

    # Recurse (nested templates: contentTemplates.mainTemplate.resources, REST {"value": [...]})
    for k, v in node.items():
        if k in ("serializedData",):
            continue
        if k == "properties" and consumed and isinstance(v, dict):
            for pv in v.values():
                if isinstance(pv, (dict, list)):
                    _walk_json(pv, inv, src)
            continue
        if isinstance(v, (dict, list)):
            _walk_json(v, inv, src)


# --------------------------------------------------------------------------- yaml (minimal)

def _parse_yaml_rule(text: str) -> dict:
    """Minimal parser for Sentinel rule YAML: top-level scalars + `query: |` block scalar."""
    out: dict = {}
    lines = text.splitlines()
    i = 0
    while i < len(lines):
        line = lines[i]
        m = re.match(r"^([A-Za-z_][A-Za-z0-9_]*):\s*(.*)$", line)
        if not m:
            i += 1
            continue
        key, val = m.group(1), m.group(2).strip()
        if val in ("|", "|-", "|+", ">", ">-", ">+") or re.match(r"^[|>][-+]?\d*$", val):
            block = []
            i += 1
            indent = None
            while i < len(lines):
                ln = lines[i]
                if ln.strip() == "":
                    block.append("")
                    i += 1
                    continue
                cur = len(ln) - len(ln.lstrip(" "))
                if indent is None:
                    indent = cur
                if cur < indent:
                    break
                block.append(ln[indent:])
                i += 1
            joined = "\n".join(block).rstrip("\n")
            out[key] = joined if val.startswith("|") else " ".join(x for x in block if x)
            continue
        if val.startswith(("'", '"')) and val.endswith(val[0]) and len(val) >= 2:
            val = val[1:-1]
        out[key] = val
        i += 1
    return out


# --------------------------------------------------------------------------- main

def process_file(path: Path, inv: Inventory):
    ext = path.suffix.lower()
    try:
        text = path.read_text(encoding="utf-8-sig")
    except (UnicodeDecodeError, OSError) as e:
        inv.warnings.append(f"{path}: cannot read ({e})")
        return
    if ext in JSON_EXTS:
        try:
            data = json.loads(text)
        except json.JSONDecodeError as e:
            inv.warnings.append(f"{path}: invalid JSON ({e})")
            return
        before = len(inv.items)
        _walk_json(data, inv, path)
        if len(inv.items) == before:
            inv.warnings.append(f"{path}: no queries found")
    elif ext in YAML_EXTS:
        doc = _parse_yaml_rule(text)
        if doc.get("query"):
            enabled = doc.get("enabled")
            inv.add(
                name=doc.get("name") or path.stem,
                source_file=path,
                source_type="rule",
                query=doc["query"],
                kind=doc.get("kind"),
                enabled=None if enabled is None else enabled.lower() == "true",
            )
        else:
            inv.warnings.append(f"{path}: YAML without query")
    elif ext in QUERY_EXTS:
        inv.add(name=path.stem, source_file=path, source_type="kql", query=text)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("paths", nargs="+", help="files or directories")
    ap.add_argument("--table", help="target table name; sets referencesTable per query")
    ap.add_argument("--out", help="write JSON here instead of stdout")
    args = ap.parse_args(argv)

    inv = Inventory(args.table)
    for p in map(Path, args.paths):
        if p.is_dir():
            for f in sorted(p.rglob("*")):
                if f.is_file() and f.suffix.lower() in JSON_EXTS | YAML_EXTS | QUERY_EXTS:
                    process_file(f, inv)
        elif p.is_file():
            process_file(p, inv)
        else:
            inv.warnings.append(f"{p}: not found")

    payload = json.dumps(inv.items, indent=2, ensure_ascii=False)
    if args.out:
        Path(args.out).write_text(payload + "\n", encoding="utf-8")
    else:
        print(payload)

    by_type: dict[str, int] = {}
    for it in inv.items:
        by_type[it["sourceType"]] = by_type.get(it["sourceType"], 0) + 1
    print(f"queries: {len(inv.items)} {by_type}", file=sys.stderr)
    if args.table:
        hits = sum(1 for it in inv.items if it["referencesTable"])
        print(f"referencing {args.table}: {hits}", file=sys.stderr)
    parser_only = [it["name"] for it in inv.items if it["parserCalls"] and it["referencesTable"] is False]
    if parser_only:
        print(f"parser/function calls without direct table reference (decide in step 4): {parser_only}", file=sys.stderr)
    disabled = sum(1 for it in inv.items if it["enabled"] is False)
    if disabled:
        print(f"disabled rules: {disabled}", file=sys.stderr)
    for w in inv.warnings:
        print(f"WARN {w}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
