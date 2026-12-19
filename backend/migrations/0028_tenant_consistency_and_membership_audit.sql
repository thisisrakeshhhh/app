-- 0028_tenant_consistency_and_membership_audit.sql
-- Phase 1: Tenant consistency, membership audit, token/membership versioning, and sync state tables.

CREATE TABLE IF NOT EXISTS tenant_migration_audit (
    id TEXT PRIMARY KEY,
    category TEXT NOT NULL,
    severity TEXT NOT NULL DEFAULT 'BLOCKING',
    entity_type TEXT NOT NULL,
    entity_id TEXT NOT NULL,
    organization_id TEXT,
    details_json TEXT NOT NULL,
    resolved_at INTEGER,
    created_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_tenant_migration_audit_cat
ON tenant_migration_audit(category, severity);

-- 1. Idempotent backfill of organizations from companies
INSERT OR IGNORE INTO organizations (id, name, is_active, created_at, updated_at)
SELECT id, name, 1, created_at, created_at FROM companies;

-- 2. Idempotent backfill of organization_memberships from users
-- Preserves exact is_active state and role (0019 CHECK supports both legacy and canonical roles).
INSERT OR IGNORE INTO organization_memberships (id, organization_id, user_id, role, is_active, created_at)
SELECT
    'mem_' || u.id,
    u.company_id,
    u.id,
    u.role,
    u.is_active,
    u.created_at
FROM users u
WHERE u.company_id IN (SELECT id FROM organizations);

-- 3. Membership migration safety audit (no silent grants or overwrites)
INSERT OR IGNORE INTO tenant_migration_audit (id, category, severity, entity_type, entity_id, organization_id, details_json, created_at)
SELECT
    'aud_orphan_' || u.id,
    'ORPHAN_USER',
    'BLOCKING',
    'user',
    u.id,
    u.company_id,
    json_object('username', u.username, 'company_id', u.company_id),
    strftime('%s', 'now')
FROM users u
WHERE u.company_id IS NULL
   OR u.company_id NOT IN (SELECT id FROM organizations);

INSERT OR IGNORE INTO tenant_migration_audit (id, category, severity, entity_type, entity_id, organization_id, details_json, created_at)
SELECT
    'aud_active_' || om.id,
    'ACTIVE_MISMATCH',
    'BLOCKING',
    'membership',
    om.id,
    om.organization_id,
    json_object('user_id', u.id, 'user_active', u.is_active, 'membership_active', om.is_active),
    strftime('%s', 'now')
FROM organization_memberships om
JOIN users u ON u.id = om.user_id
WHERE u.company_id = om.organization_id
  AND u.is_active != om.is_active;

INSERT OR IGNORE INTO tenant_migration_audit (id, category, severity, entity_type, entity_id, organization_id, details_json, created_at)
SELECT
    'aud_inv_role_' || om.id,
    'INVALID_MEMBERSHIP_ROLE',
    'BLOCKING',
    'membership',
    om.id,
    om.organization_id,
    json_object('user_id', om.user_id, 'role', om.role),
    strftime('%s', 'now')
FROM organization_memberships om
WHERE (
    CASE UPPER(TRIM(om.role))
        WHEN 'SALESPERSON' THEN 'SALES'
        WHEN 'WAREHOUSE_MANAGER' THEN 'WAREHOUSE'
        WHEN 'DELIVERY_EXECUTIVE' THEN 'DELIVERY'
        ELSE UPPER(TRIM(om.role))
    END
) NOT IN ('OWNER', 'ADMIN', 'SALES_MANAGER', 'ACCOUNTANT', 'WAREHOUSE', 'SALES', 'DELIVERY', 'RETAILER');

INSERT OR IGNORE INTO tenant_migration_audit (id, category, severity, entity_type, entity_id, organization_id, details_json, created_at)
SELECT
    'aud_role_drift_' || om.id,
    'HOME_ORG_ROLE_DRIFT',
    'WARN',
    'membership',
    om.id,
    om.organization_id,
    json_object('user_id', u.id, 'user_role', u.role, 'membership_role', om.role),
    strftime('%s', 'now')
FROM organization_memberships om
JOIN users u ON u.id = om.user_id
WHERE u.company_id = om.organization_id
  AND (
      CASE UPPER(TRIM(u.role))
          WHEN 'SALESPERSON' THEN 'SALES'
          WHEN 'WAREHOUSE_MANAGER' THEN 'WAREHOUSE'
          WHEN 'DELIVERY_EXECUTIVE' THEN 'DELIVERY'
          ELSE UPPER(TRIM(u.role))
      END
  ) != (
      CASE UPPER(TRIM(om.role))
          WHEN 'SALESPERSON' THEN 'SALES'
          WHEN 'WAREHOUSE_MANAGER' THEN 'WAREHOUSE'
          WHEN 'DELIVERY_EXECUTIVE' THEN 'DELIVERY'
          ELSE UPPER(TRIM(om.role))
      END
  );

-- 4. Token & membership versioning + extend organization_memberships CHECK to include SALES_MANAGER & ACCOUNTANT
ALTER TABLE users ADD COLUMN token_version INTEGER NOT NULL DEFAULT 1;
ALTER TABLE sessions ADD COLUMN token_version INTEGER NOT NULL DEFAULT 1;

CREATE TABLE organization_memberships_new (
    id TEXT PRIMARY KEY,
    organization_id TEXT NOT NULL,
    user_id TEXT NOT NULL,
    role TEXT NOT NULL CHECK(role IN ('OWNER', 'ADMIN', 'SALES_MANAGER', 'ACCOUNTANT', 'SALES', 'SALESPERSON', 'WAREHOUSE', 'WAREHOUSE_MANAGER', 'DELIVERY', 'DELIVERY_EXECUTIVE', 'RETAILER')),
    is_active INTEGER NOT NULL DEFAULT 1,
    membership_version INTEGER NOT NULL DEFAULT 1,
    created_at INTEGER NOT NULL,
    FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE CASCADE,
    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
    UNIQUE(organization_id, user_id)
);
INSERT INTO organization_memberships_new (id, organization_id, user_id, role, is_active, membership_version, created_at)
SELECT id, organization_id, user_id, role, is_active, 1, created_at FROM organization_memberships;
DROP TABLE organization_memberships;
ALTER TABLE organization_memberships_new RENAME TO organization_memberships;
CREATE INDEX IF NOT EXISTS idx_org_memberships_user ON organization_memberships(user_id, is_active);
CREATE INDEX IF NOT EXISTS idx_org_memberships_org ON organization_memberships(organization_id, is_active);

-- 5. Tenant-scoped sync cursor & offline reconciliation tables
CREATE TABLE IF NOT EXISTS tenant_sync_sequences (
    organization_id TEXT PRIMARY KEY REFERENCES organizations(id),
    current_seq INTEGER NOT NULL DEFAULT 0,
    updated_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS sync_change_log (
    organization_id TEXT NOT NULL REFERENCES organizations(id),
    seq INTEGER NOT NULL,
    entity_type TEXT NOT NULL,
    entity_id TEXT NOT NULL,
    op TEXT NOT NULL CHECK (op IN ('UPSERT', 'DELETE')),
    payload_json TEXT,
    created_at INTEGER NOT NULL,
    PRIMARY KEY (organization_id, seq)
);

CREATE INDEX IF NOT EXISTS idx_sync_change_log_org_entity
ON sync_change_log(organization_id, entity_type, entity_id);

CREATE TABLE IF NOT EXISTS offline_reconciliation_queue (
    id TEXT PRIMARY KEY,
    organization_id TEXT NOT NULL REFERENCES organizations(id),
    user_id TEXT NOT NULL REFERENCES users(id),
    claim_id TEXT,
    route_execution_id TEXT,
    claim_epoch INTEGER,
    idempotency_key TEXT NOT NULL,
    mutation_type TEXT NOT NULL,
    payload_json TEXT NOT NULL,
    reason TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'PENDING_SUPERVISOR_RECONCILIATION',
    reviewed_by TEXT,
    reviewed_at INTEGER,
    created_at INTEGER NOT NULL,
    UNIQUE (organization_id, idempotency_key)
);

CREATE INDEX IF NOT EXISTS idx_offline_recon_org_status
ON offline_reconciliation_queue(organization_id, status);
