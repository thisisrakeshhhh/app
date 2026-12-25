import { Miniflare, convertV4MiniflareOptions } from 'miniflare';
import { build } from 'esbuild';
import { readFile, readdir } from 'node:fs/promises';
import { spawnSync } from 'node:child_process';

const bundle = await build({
  entryPoints: ['src/index.ts'],
  bundle: true,
  write: false,
  format: 'esm',
  platform: 'browser',
  target: 'es2022'
});

const mf = new Miniflare(convertV4MiniflareOptions({
  modules: true,
  script: bundle.outputFiles[0].text,
  compatibilityDate: '2024-03-20',
  d1Databases: ['DB'],
  bindings: {
    JWT_SECRET: 'isolated-test-secret-not-for-deployment',
    JWT_ACCESS_EXPIRY: '86400',
    JWT_REFRESH_EXPIRY: '2592000',
    ENVIRONMENT: 'development',
    ENABLE_TEST_FAILURE_INJECTION: 'true',
    SMS_MODE: 'simulated'
  },
  port: 0
}));

function splitSqlStatements(sql) {
  const parts = [];
  let cur = '', inSingle = false, inDouble = false, inLine = false, inBlock = false, beginDepth = 0;
  for (let i = 0; i < sql.length; i++) {
    const ch = sql[i], nxt = sql[i + 1] || '';
    if (inLine) { cur += ch; if (ch === '\n') inLine = false; continue; }
    if (inBlock) { cur += ch; if (ch === '*' && nxt === '/') { cur += nxt; i++; inBlock = false; } continue; }
    if (inSingle) { cur += ch; if (ch === "'" && nxt === "'") { cur += nxt; i++; } else if (ch === "'") inSingle = false; continue; }
    if (inDouble) { cur += ch; if (ch === '"' && nxt === '"') { cur += nxt; i++; } else if (ch === '"') inDouble = false; continue; }
    if (ch === '-' && nxt === '-') { cur += ch + nxt; i++; inLine = true; continue; }
    if (ch === '/' && nxt === '*') { cur += ch + nxt; i++; inBlock = true; continue; }
    if (ch === "'") { cur += ch; inSingle = true; continue; }
    if (ch === '"') { cur += ch; inDouble = true; continue; }
    if (/[A-Za-z_]/.test(ch) && (i === 0 || !/[A-Za-z0-9_]/.test(sql[i - 1]))) {
      const rest = sql.slice(i);
      const bm = rest.match(/^(BEGIN)\b/i);
      const em = rest.match(/^(END)\b/i);
      const cm = rest.match(/^(CASE)\b/i);
      if (bm && !/^BEGIN\s*(TRANSACTION|IMMEDIATE|DEFERRED|EXCLUSIVE)?\s*;/i.test(rest)) beginDepth++;
      else if (cm) beginDepth++;
      else if (em && beginDepth > 0) beginDepth--;
    }
    cur += ch;
    if (ch === ';' && beginDepth === 0) {
      if (cur.trim()) parts.push(cur);
      cur = '';
    }
  }
  if (cur.trim()) parts.push(cur);
  return parts;
}

try {
  const db = await mf.getD1Database('DB');
  async function sql(path) {
    const source = await readFile(path, 'utf8');
    const split = spawnSync('python', ['-c', `import sys,sqlite3,json
s=sys.stdin.read(); parts=[]; current=''
for ch in s:
 current+=ch
 if ch==';' and sqlite3.complete_statement(current):
  parts.append(current);current=''
print(json.dumps(parts))`], { input: source, encoding: 'utf8' });
    const statements = split.status === 0 ? JSON.parse(split.stdout) : splitSqlStatements(source);
    await db.batch(statements.map(s => db.prepare(s)));
  }

  for (const file of (await readdir('migrations')).filter(x => x.endsWith('.sql')).sort()) {
    if (file.startsWith('0007')) await sql('seeds/dev_seeds.sql');
    await sql(`migrations/${file}`);
  }

  const url = (await mf.ready).toString().replace(/\/$/, '');
  console.log(`SERVER_READY: ${url}`);

  // Keep alive until killed or stdin closes
  process.stdin.resume();
  await new Promise((resolve) => {
    process.stdin.on('end', resolve);
    process.on('SIGINT', resolve);
    process.on('SIGTERM', resolve);
  });
} finally {
  await mf.dispose();
}
