import assert from 'node:assert/strict';

console.log('====================================================');
console.log('🧪 TESTING ROUTEFLOW WEB AUTHENTICATION SUITE');
console.log('====================================================');

const API_BASE = 'https://routeflow-api-staging.thisisrakesh21.workers.dev';

// Test 1: Real login with valid credentials (owner)
console.log('\n--- Test 1: Live Staging Auth Login (Owner) ---');
try {
  const res = await fetch(`${API_BASE}/auth/login`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      username: 'owner',
      password: 'RouteFlow@2026!',
      device_id: 'test_auth_script',
    }),
  });

  console.log(`Response status: ${res.status}`);
  const data = await res.json();
  assert.equal(res.status, 200, 'Owner login should return 200 OK');
  assert.ok(data.access_token, 'Response must include access_token');
  assert.ok(data.user, 'Response must include user profile');
  assert.equal(data.user.role, 'OWNER', 'User role must be OWNER');
  console.log(`✓ Owner authenticated successfully! Token length: ${data.access_token.length}, User ID: ${data.user.id}`);

  // Test 2: Role mapping to canonical role
  console.log('\n--- Test 2: Canonical Role Mapping ---');
  function mapRoleToCanonical(backendRole) {
    const r = (backendRole || '').toUpperCase();
    if (r.includes('WAREHOUSE')) return 'WAREHOUSE';
    if (r.includes('SALES')) return 'SALES';
    if (r.includes('DELIVERY')) return 'DELIVERY';
    if (r.includes('ADMIN')) return 'ADMIN';
    return 'OWNER';
  }

  assert.equal(mapRoleToCanonical('OWNER'), 'OWNER');
  assert.equal(mapRoleToCanonical('ADMIN'), 'ADMIN');
  assert.equal(mapRoleToCanonical('SALESPERSON'), 'SALES');
  assert.equal(mapRoleToCanonical('FIELD_SALES_REP'), 'SALES');
  assert.equal(mapRoleToCanonical('WAREHOUSE_MANAGER'), 'WAREHOUSE');
  assert.equal(mapRoleToCanonical('DELIVERY_EXECUTIVE'), 'DELIVERY');
  console.log('✓ All 6 backend roles map correctly to Canonical Roles');

  // Test 3: Authenticated /me endpoint check
  console.log('\n--- Test 3: Token Verification with /me ---');
  const meRes = await fetch(`${API_BASE}/me`, {
    headers: {
      Authorization: `Bearer ${data.access_token}`,
    },
  });
  console.log(`/me status: ${meRes.status}`);
  assert.equal(meRes.status, 200);
  const meData = await meRes.json();
  assert.equal(meData.sub, data.user.id);
  console.log(`✓ /me confirmed token is valid for user: ${meData.name} (${meData.role})`);

  // Test 4: Invalid credentials rejection
  console.log('\n--- Test 4: Invalid Credentials Rejection ---');
  const badRes = await fetch(`${API_BASE}/auth/login`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      username: 'owner',
      password: 'WrongPassword@123',
    }),
  });
  console.log(`Bad login status: ${badRes.status}`);
  assert.equal(badRes.status, 401, 'Invalid password must return 401 Unauthorized');
  const badData = await badRes.json();
  assert.equal(badData.error, 'Invalid credentials');
  console.log(`✓ Invalid password correctly rejected with: "${badData.error}"`);

  // Test 5: All Seeded Role Logins
  console.log('\n--- Test 5: All Seeded Role Logins ---');
  const rolesToTest = [
    { username: 'owner', expectedRole: 'OWNER', canonical: 'OWNER' },
    { username: 'admin', expectedRole: 'ADMIN', canonical: 'ADMIN' },
    { username: 'sales', expectedRole: 'SALESPERSON', canonical: 'SALES' },
    { username: 'warehouse', expectedRole: 'WAREHOUSE_MANAGER', canonical: 'WAREHOUSE' },
    { username: 'delivery', expectedRole: 'DELIVERY_EXECUTIVE', canonical: 'DELIVERY' },
  ];

  for (const r of rolesToTest) {
    const roleRes = await fetch(`${API_BASE}/auth/login`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        username: r.username,
        password: 'RouteFlow@2026!',
      }),
    });
    assert.equal(roleRes.status, 200, `Login for ${r.username} must return 200 OK`);
    const roleData = await roleRes.json();
    assert.equal(roleData.user.role, r.expectedRole);
    assert.equal(mapRoleToCanonical(roleData.user.role), r.canonical);
    console.log(`✓ [${r.username}] Logged in as ${roleData.user.name} (${roleData.user.role}) -> ${r.canonical}`);
  }

  console.log('\n====================================================');
  console.log('🎉 ALL AUTHENTICATION TESTS PASSED (100%)');
  console.log('====================================================');
} catch (err) {
  console.error('❌ Auth test error:', err);
  process.exit(1);
}
