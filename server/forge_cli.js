// The Claude Code CLI (`claude -p`) for the spell forge. The host must have Claude Code installed and logged in.
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const FULL_FLAGS = ['--tools', '', '--no-session-persistence', '--strict-mcp-config', '--disable-slash-commands'];

export const CLI_MODEL = process.env.SPELL_MODEL || 'haiku';
export const CLAUDE_BIN = process.env.CLAUDE_BIN || 'claude';
const TIMEOUT_MS = Number(process.env.SPELL_TIMEOUT_MS) || 60000;
let useFullFlags = true;

/** true when the claude binary is on the PATH (or CLAUDE_BIN is a file). */
export function cliAvailable() {
  if (CLAUDE_BIN.includes('/') || CLAUDE_BIN.includes('\\')) return fs.existsSync(CLAUDE_BIN);
  const exts = process.platform === 'win32' ? ['.cmd', '.exe', '.bat', ''] : [''];
  for (const dir of String(process.env.PATH || '').split(path.delimiter)) {
    for (const e of exts) {
      if (dir && fs.existsSync(path.join(dir, CLAUDE_BIN + e))) return true;
    }
  }
  return false;
}

/** One `claude -p` call with the system prompt in a file. Resolves {text, cost, usage}. */
export function runClaude(prompt, systemFile, timeoutMs = TIMEOUT_MS) {
  return new Promise((resolve, reject) => {
    const args = ['-p', '--output-format', 'json', '--model', CLI_MODEL, '--system-prompt-file', systemFile];
    if (useFullFlags) args.push(...FULL_FLAGS);
    const isWin = process.platform === 'win32';
    const child = spawn(CLAUDE_BIN, isWin ? args.map((a) => (/[\s"]|^$/.test(a) ? `"${a.replace(/"/g, '\\"')}"` : a)) : args, {
      cwd: os.tmpdir(),
      shell: isWin,
      env: process.env,
      stdio: ['pipe', 'pipe', 'pipe'],
    });
    let out = '';
    let err = '';
    const timer = setTimeout(() => { child.kill('SIGKILL'); reject(new Error('claude timed out')); }, timeoutMs);
    child.stdout.on('data', (d) => { out += d; });
    child.stderr.on('data', (d) => { err += d; });
    child.on('error', (e) => { clearTimeout(timer); reject(new Error(`cannot start "${CLAUDE_BIN}": ${e.message}`)); });
    child.on('close', (code) => {
      clearTimeout(timer);
      if (code !== 0 && useFullFlags && /unknown option|unrecognized/i.test(err)) {
        // Older Claude Code: retry with the minimal flag set.
        useFullFlags = false;
        runClaude(prompt, systemFile, timeoutMs).then(resolve, reject);
        return;
      }
      let parsed;
      try { parsed = JSON.parse(out); } catch {
        reject(new Error(`claude exited ${code}: ${(err || out).trim().slice(0, 300)}`));
        return;
      }
      if (parsed.is_error) { reject(new Error(String(parsed.result || 'claude error').slice(0, 300))); return; }
      resolve({ text: String(parsed.result || ''), cost: parsed.total_cost_usd || 0, usage: parsed.usage || null });
    });
    child.stdin.end(prompt);
  });
}
