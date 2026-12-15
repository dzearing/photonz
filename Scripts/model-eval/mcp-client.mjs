// A minimal MCP client over the Photonz bridge (Scripts/photonz-mcp.sh), for
// the model eval's own measuring and rendering after an agent has built.
//
//   import { connect } from './mcp-client.mjs'
//   const mcp = await connect({ app: 'probe' })
//   const tools = await mcp.list()
//   const answer = await mcp.call('read_document', { document: 'd2' })
//   mcp.close()
//
// Run on its own it prints the tool list's description sizes:
//   node Scripts/model-eval/mcp-client.mjs sizes
import { spawn } from 'node:child_process';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const repo = path.resolve(here, '..', '..');

export async function connect({ app = 'probe', timeoutMs = 120000 } = {}) {
  const child = spawn(path.join(repo, 'Scripts/photonz-mcp.sh'), [], {
    env: { ...process.env, PHOTONZ_APP: app },
    stdio: ['pipe', 'pipe', 'pipe'],
  });
  let buffer = '';
  let next = 1;
  const waiting = new Map();
  child.stdout.on('data', chunk => {
    buffer += chunk.toString('utf8');
    let at;
    while ((at = buffer.indexOf('\n')) >= 0) {
      const line = buffer.slice(0, at).trim();
      buffer = buffer.slice(at + 1);
      if (!line) continue;
      let message;
      try { message = JSON.parse(line); } catch { continue; }
      const w = waiting.get(message.id);
      if (w) { waiting.delete(message.id); clearTimeout(w.timer); w.resolve(message); }
    }
  });
  child.stderr.on('data', () => {});
  const request = (method, params) => new Promise((resolve, reject) => {
    const id = next++;
    const timer = setTimeout(() => { waiting.delete(id); reject(new Error(`${method} took over ${timeoutMs} ms`)); }, timeoutMs);
    waiting.set(id, { resolve, timer });
    child.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, method, params }) + '\n');
  });
  const hello = await request('initialize', {
    protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'model-eval', version: '1' },
  });
  if (hello.error) throw new Error('initialize: ' + JSON.stringify(hello.error));
  child.stdin.write(JSON.stringify({ jsonrpc: '2.0', method: 'notifications/initialized' }) + '\n');
  return {
    async list() {
      const r = await request('tools/list', {});
      if (r.error) throw new Error('tools/list: ' + JSON.stringify(r.error));
      return r.result.tools;
    },
    /// The answer's text parts joined, its images as base64 PNGs, and whether it was refused.
    async call(name, args) {
      const r = await request('tools/call', { name, arguments: args });
      if (r.error) return { error: true, text: JSON.stringify(r.error), images: [] };
      const content = r.result?.content || [];
      return {
        error: !!r.result?.isError,
        text: content.filter(c => c.type === 'text').map(c => c.text).join('\n'),
        images: content.filter(c => c.type === 'image').map(c => c.data),
      };
    },
    close() { try { child.stdin.end(); } catch {} setTimeout(() => child.kill(), 500).unref(); },
  };
}

/// What the tool list costs an agent to read: every tool's own description,
/// and the whole list as JSON (names, descriptions, argument schemas).
export function descriptionSizes(tools) {
  const own = tools.map(t => ({ name: t.name, description: (t.description || '').length }));
  own.sort((a, b) => b.description - a.description);
  return {
    tools: tools.length,
    descriptionsTotal: own.reduce((s, t) => s + t.description, 0),
    wholeListJSON: JSON.stringify(tools).length,
    longest: own.slice(0, 3),
    model_solid: {
      description: own.find(t => t.name === 'model_solid')?.description ?? null,
      withSchema: JSON.stringify(tools.find(t => t.name === 'model_solid') || {}).length,
    },
  };
}

if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  const mcp = await connect();
  try {
    // A tool call starts the probe; with it closed the bridge answers the
    // tool list from the handshake the last launch left, which may be stale.
    if (process.argv[2] === 'sizes') {
      await mcp.call('list_documents', {});
      console.log(JSON.stringify(descriptionSizes(await mcp.list()), null, 2));
    }
  } finally { mcp.close(); }
}
