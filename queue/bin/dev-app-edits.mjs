#!/usr/bin/env node
// Whether the running Photonz Dev holds work a quit could lose: any open
// document with a step to undo. Prints "none", or one title a line, or
// "unknown" when the app does not answer. refresh-dev-app.sh asks before it
// closes the app: until 2026-12-27 it killed the app six seconds after asking
// it to quit, straight through the "unsaved changes" question.
import { spawn } from 'node:child_process';
const helper = process.argv[2];
const child = spawn(helper, [], { env: { ...process.env, PHOTONZ_APP: 'dev' }, stdio: ['pipe', 'pipe', 'ignore'] });
const end = (line) => { console.log(line); child.kill(); process.exit(0); };
setTimeout(() => end('unknown'), 8000);
child.on('error', () => end('unknown'));
child.on('exit', () => end('unknown'));
child.stdin.on('error', () => {});
const send = (m) => child.stdin.write(JSON.stringify({ jsonrpc: '2.0', ...m }) + '\n');
let text = '';
child.stdout.on('data', (d) => {
  text += d;
  const lines = text.split('\n'); text = lines.pop();
  for (const l of lines) {
    let m; try { m = JSON.parse(l); } catch { continue; }
    if (m.id === 1) { send({ method: 'notifications/initialized' }); send({ id: 2, method: 'tools/call', params: { name: 'list_documents', arguments: {} } }); }
    if (m.id === 2) {
      try {
        const edited = JSON.parse(m.result.content[0].text).filter((x) => x.canUndo || x.canRedo);
        end(edited.length ? edited.map((x) => x.title || 'Untitled').join('\n') : 'none');
      } catch { end('unknown'); }
    }
  }
});
send({ id: 1, method: 'initialize', params: { protocolVersion: '2024-11-05', capabilities: {}, clientInfo: { name: 'dev-app-edits', version: '1' } } });
