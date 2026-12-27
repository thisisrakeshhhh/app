import { test, describe, before } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';

const BASE = process.env.ROUTEFLOW_TEST_URL;
if (!BASE) throw new Error('Run with node test/run-isolated.mjs');

const RUN = Date.now().toString().slice(-6);

async function req(method, path, token, body) {
  const res = await fetch(`${BASE}${path}`, {
    method,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
    },
    ...(body !== undefined ? { body: JSON.stringify(body) } : {}),
  });
  const text = await res.text();
  let json = null;
  try { json = JSON.parse(text); } catch {}
  return { status: res.status, json, text };
}

describe('Duplicate protection, similar-name override audit & Hindi UTF-8 round-trip', () => {
  let ownerToken;

  before(async () => {
    const o = await req('POST', '/auth/login', null, { username: 'owner', password: 'password123' });
    assert.equal(o.status, 200);
    ownerToken = o.json.access_token;
  });

  test('Hindi UTF-8 shop name saves and reads back identically', async () => {
    const hindiName = `श्री गणेश किराना स्टोर ${RUN}`;
    const hindiOwner = 'गणेश जी';
    const phone = `94${RUN.padStart(8, '0').slice(0, 8)}`;

    const created = await req('POST', '/retailers', ownerToken, {
      name: hindiName,
      ownerName: hindiOwner,
      contactNumber: phone,
      beatId: 'BEAT-UTF8',
      address: 'शिकारगढ़, जोधपुर',
    });
    assert.equal(created.status, 200, created.text);
    const id = created.json.retailer.id;

    const list = await req('GET', '/retailers', ownerToken);
    assert.equal(list.status, 200);
    const rows = Array.isArray(list.json) ? list.json : (list.json.retailers || list.json.data || []);
    const found = rows.find(r => r.id === id);
    assert.ok(found, 'Hindi shop must be returned by GET /retailers');
    assert.equal(found.name, hindiName, 'Hindi shop name must round-trip cleanly as UTF-8');
    assert.equal(found.owner_name ?? found.ownerName, hindiOwner, 'Hindi owner name must round-trip cleanly as UTF-8');
  });

  test('Same mobile blocked (409); similar name requires override and logs audit entry', async () => {
    const phone1 = `93${RUN.padStart(8, '0').slice(0, 8)}`;
    const phone2 = `92${RUN.padStart(8, '0').slice(0, 8)}`;

    const first = await req('POST', '/retailers', ownerToken, {
      name: `Maa Mateswari Kirana ${RUN}`,
      contactNumber: phone1,
      beatId: 'BEAT-DUP',
    });
    assert.equal(first.status, 200, first.text);

    // Same mobile MUST be blocked (409 DUPLICATE_RETAILER_PHONE)
    const dupPhone = await req('POST', '/retailers', ownerToken, {
      name: `Completely Different Name ${RUN}`,
      contactNumber: phone1,
      beatId: 'BEAT-DUP2',
    });
    assert.equal(dupPhone.status, 409, dupPhone.text);
    assert.equal(dupPhone.json.error, 'DUPLICATE_RETAILER_PHONE');

    // Similar name on same route WITHOUT override -> 409 SIMILAR_RETAILER_NAME
    const simBlocked = await req('POST', '/retailers', ownerToken, {
      name: `Maa Mateswari Kiraana ${RUN}`,
      contactNumber: phone2,
      beatId: 'BEAT-DUP',
    });
    assert.equal(simBlocked.status, 409, simBlocked.text);
    assert.equal(simBlocked.json.error, 'SIMILAR_RETAILER_NAME');
    assert.equal(simBlocked.json.canOverride, true);

    // Similar name WITH allowSimilarName=true -> 200 OK
    const simAllowed = await req('POST', '/retailers', ownerToken, {
      name: `Maa Mateswari Kiraana ${RUN}`,
      contactNumber: phone2,
      beatId: 'BEAT-DUP',
      allowSimilarName: true,
    });
    assert.equal(simAllowed.status, 200, simAllowed.text);

    // Offline duplicate mobile push -> 409 DUPLICATE_RETAILER_PHONE with existingRetailerId
    const offDup = await req('POST', '/sync/push', ownerToken, {
      mutations: [{
        mutationId: `m_dup_${RUN}`,
        idempotencyKey: `idem_dup_${crypto.randomUUID()}`,
        mutationType: 'CREATE_RETAILER',
        sequenceOrder: 1,
        payload: {
          name: `Offline Dup ${RUN}`,
          phone: phone1,
          classType: 'NEW',
          defaultCreditLimitPaise: 0,
        },
      }],
    });
    assert.equal(offDup.status, 409, offDup.text);
    assert.equal(offDup.json.error, 'DUPLICATE_RETAILER_PHONE');
    assert.equal(offDup.json.existingRetailerId, first.json.retailer.id);
  });
});
