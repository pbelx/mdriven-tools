---
name: mdriven-eval
description: Evaluate OCL (Object Constraint Language) queries or Action Language expressions against an active MDriven Designer model via its MCP server endpoint. Use for inspecting meta-model elements, querying classes, checking model errors, or running model transformations.
---

# MDriven Model Evaluation & Inspection

Interact with a running MDriven Designer instance via its MCP server (default port or user-specified port like `9999`).

## Usage

### Evaluate OCL Query (Read-only)

```powershell
node .agents/skills/mdriven-eval/scripts/eval.mjs -p <port> "<OCL_Expression>"
```

### Evaluate Action Language (State-modifying)

```powershell
node .agents/skills/mdriven-eval/scripts/eval.mjs -p <port> -a "<Action_Expression>"
```

(Fallback PowerShell: `powershell -NoProfile -ExecutionPolicy Bypass -File .agents/skills/mdriven-eval/scripts/eval_mdriven.ps1 -Port <port> -Expression "<expression>"`; add `-Action` for Action Language.)

### Save the model (instead of asking the user for Ctrl+S)

```powershell
node .agents/skills/mdriven-eval/scripts/save.mjs -p <port>
```

Calls the Designer tool `MCPTool_MDrivenDesigner_SaveToUpdateRunningApp`: it writes the `.modlr` (same as Ctrl+S) and updates the running Turnkey prototype, so the browser shows the change after a reload. The tool answers `Saved started` before the file is written, so the script waits until the `.modlr` file time changes and prints `ok`, `file`, `savedAt` and `modelErrorCount`.

- Check `modelErrorCount` is 0 before saving.
- Newer Designer builds also have a `MCPTool_MDrivenDesigner_GetCurrentErrors` tool that lists just the errors. Older builds do not, so `modelErrorCount` from an evaluation stays the check that works everywhere.
- It saves everything open in the Designer, including the user's own unsaved edits. If the user is in the middle of a change, ask before saving.
- It does not reload files under `<Model>_AssetsTK\EXT_Components`; new or changed external components still need a Turnkey server restart.
- If it reports `ok: false` (file unchanged), ask the user to save with Ctrl+S.
- `MCPTool_MDrivenDesigner_GetLoadedMDrivenDesignerFile` returns the path of the open `.modlr`; use it to confirm which model a port serves.

Node's `fetch` refuses ports it treats as unsafe, including 6665-6669, and reports only `fetch failed`. If `curl` reaches the port but the Node script fails, use the PowerShell script for that port.

Several ports can reach the same Designer, and a port can keep serving a previously opened model. Before writing, confirm which model a port serves (for example, count `Span.allinstances` or look for a known ViewModel) and compare it with the Designer window title.

## Efficient evaluation

Node output is compact JSON: `ok`, `result`, `errors`, `modelErrorCount`, and `createdObjects` when present. `--debug` adds the echoed expression and full `rawInner`; use it only for response troubleshooting. PowerShell uses `-RawResponse` for those details.

For related queries, use `--batch-file <file>` or `--batch-file -` for stdin. Supply a JSON array:

```json
[
  {"expression":"Class.allinstances->collect(c|c.Name)"},
  {"expression":"Span.allinstances->collect(s|s.Name)"}
]
```

On Windows, do not pipe a PowerShell here-string into `--batch-file -`: PowerShell adds a byte-order mark and the script fails with `Unexpected token ﻿ in JSON at position 0`. Write the JSON file from Bash (a heredoc) or Node, and pass its path.

Each entry accepts `expression`, optional `action` (boolean), `context` (string), and `returnAggregates` (boolean). Entries inherit CLI options unless overridden. The entire input is validated first; jobs then execute sequentially over one session. Execution stops at the first failure and reports completed results, zero-based `failedIndex`, and `skippedCount`. Batches are not transactions: earlier mutations remain applied. Do not blindly retry a failed mutation batch.

Expression and MCP tool failures exit nonzero. Model errors are returned separately and remain visible on successful evaluations. Filter and project in OCL before returning large collections; keep aggregates off unless needed.

## Evaluator gotchas (verified on Designer metamodel)

- **Quotes:** escape a quote inside an OCL string literal with a backslash: `'\'text\''`. Doubled quotes (`''`) are a syntax error.
- **Precedence:** parenthesise comparisons inside `and`/`or`: `(a.Name='x') and (b.State='y')`. Otherwise you may get `String does not conform to Boolean`.
- **`substring` is 1-based:** `s.substring(start, end)` counts from 1 and includes `end`, as in standard OCL: `'abcdefghij'.substring(1,4)` gives `'abcd'`, and `substring(3,4)` gives `'cd'`. `.Substring` is the same operation, not .NET's 0-based one, so `Substring(0,4)` throws `StartIndex cannot be less than zero`. An `end` past the string's end is safe (`'abc'.substring(1,4)` gives `'abc'`), and a null string gives `''` (checked on ecommerce v13, 2026-12-04).
- **Empty checks:** `String.notEmpty` is not available on attributes; use `not x.isNullOrEmpty`.
- **Assignment after `let ... in`:** wrap it, as in `(b.MaxSize := a.MaxSize)`. Without parentheses, the evaluator reported `"a" is not a type name`.
- **Long values (CSS, expressions):** build the string in a PowerShell variable, interpolate it into the expression, then read the value back and compare it with the string sent. Back up the previous value to a file first.
- **PowerShell script errors:** `eval_mdriven.ps1` reports failures with `Write-Error`, which stops a script that runs several queries. Wrap each call in `try { & $script ... -ErrorAction Stop } catch { ... }` when running a list of queries.
