#!/usr/bin/env node
// Save the model open in the Designer (same as Ctrl+S) and update the running Turnkey prototype.
// The tool answers "Saved started" before the file is written, so this waits until the .modlr file changes.
import { stat } from 'node:fs/promises';
import { MDrivenClient } from '../../_common/mdriven-client.mjs';

const usage = 'Usage: node save.mjs [-p port] [--timeout seconds]';
const args = process.argv.slice(2);
let port = 9999, timeout = 90;
for (let i = 0; i < args.length; i++) {
  if (args[i] === '-p' || args[i] === '--port') port = Number(args[++i]);
  else if (args[i] === '--timeout') timeout = Number(args[++i]);
  else if (args[i] === '-h' || args[i] === '--help') { console.log(usage); process.exit(0); }
  else { console.error(usage); process.exit(1); }
}

try {
  const client = new MDrivenClient({ port });
  const file = (await client.callTool('MCPTool_MDrivenDesigner_GetLoadedMDrivenDesignerFile')).trim();
  const before = (await stat(file)).mtimeMs;
  const errors = (await client.evaluateOCL('1')).errors;
  const reply = await client.callTool('MCPTool_MDrivenDesigner_SaveToUpdateRunningApp');
  const end = Date.now() + timeout * 1000;
  let after = before;
  while (after === before && Date.now() < end) {
    await new Promise(r => setTimeout(r, 2000));
    after = (await stat(file)).mtimeMs;
  }
  const saved = after !== before;
  console.log(JSON.stringify({ ok: saved, file, reply, savedAt: saved ? new Date(after).toISOString() : null, modelErrorCount: errors.length }));
  if (!saved) { console.error(`File did not change within ${timeout}s; ask the user to save (Ctrl+S).`); process.exitCode = 1; }
} catch (error) {
  console.error(JSON.stringify({ ok: false, error: error.message }));
  process.exitCode = 1;
}
