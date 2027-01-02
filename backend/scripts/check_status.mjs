/**
 * Read-only health check script for Routidrow Cloudflare Workers.
 * Safe to run anytime — prints NO secrets, tokens, or user data.
 *
 * Usage:
 *   node backend/scripts/check_status.mjs
 */

const ENDPOINTS = [
  {
    name: 'staging',
    url: 'https://routeflow-api-staging.thisisrakesh21.workers.dev',
  },
  {
    name: 'production',
    url: 'https://routeflow-api-production.thisisrakesh21.workers.dev',
  },
];

async function checkWorker(entry) {
  const started = Date.now();
  try {
    const res = await fetch(`${entry.url}/health`, {
      method: 'GET',
      signal: AbortSignal.timeout(10000),
    });
    const ms = Date.now() - started;
    let body = '';
    try {
      const json = await res.json();
      body = JSON.stringify(json);
    } catch {
      body = (await res.text().catch(() => '')).slice(0, 120);
    }
    const ok = res.ok;
    console.log(
      `${ok ? 'PASS' : 'WARN'} | ${entry.name.padEnd(10)} | HTTP ${res.status} | ${ms}ms | ${body}`
    );
    return ok;
  } catch (err) {
    const ms = Date.now() - started;
    console.log(
      `FAIL | ${entry.name.padEnd(10)} | ${ms}ms | ${err?.message || String(err)}`
    );
    return false;
  }
}

console.log('Checking Routidrow Cloudflare Workers (read-only)...\n');
const results = await Promise.all(ENDPOINTS.map(checkWorker));
const passed = results.filter(Boolean).length;
console.log(`\nSummary: ${passed}/${ENDPOINTS.length} healthy`);
process.exit(passed === ENDPOINTS.length ? 0 : 1);
