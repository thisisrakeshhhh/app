-- 0032_route_manager_role.sql
-- Adds the dedicated ROUTE_MANAGER role as the 6th standard distributor staff role.
-- Scoped strictly to route planning, editing, publishing, ordering, and assignment.

CREATE TABLE organization_memberships_new (
    id TEXT PRIMARY KEY,
    organization_id TEXT NOT NULL,
    user_id TEXT NOT NULL,
    role TEXT NOT NULL CHECK(role IN (
        'DISTRIBUTOR_OWNER', 'DISTRIBUTOR_ADMIN', 'SALES', 'INVENTORY', 'DELIVERY', 'ROUTE_MANAGER',
        'OWNER', 'ADMIN', 'SALES_MANAGER', 'ACCOUNTANT', 'SALESPERSON',
        'WAREHOUSE', 'WAREHOUSE_MANAGER', 'DELIVERY_EXECUTIVE', 'RETAILER'
    )),
    is_active INTEGER NOT NULL DEFAULT 1,
    membership_version INTEGER NOT NULL DEFAULT 1,
    created_at INTEGER NOT NULL,
    FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE CASCADE,
    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
    UNIQUE(organization_id, user_id)
);

INSERT INTO organization_memberships_new (id, organization_id, user_id, role, is_active, membership_version, created_at)
SELECT id, organization_id, user_id, role, is_active, COALESCE(membership_version, 1), created_at
FROM organization_memberships;

DROP TABLE organization_memberships;
ALTER TABLE organization_memberships_new RENAME TO organization_memberships;

CREATE INDEX IF NOT EXISTS idx_org_memberships_user ON organization_memberships(user_id, is_active);
CREATE INDEX IF NOT EXISTS idx_org_memberships_org ON organization_memberships(organization_id, is_active);

-- Backfill any ROUTE_MANAGER users inserted before this migration expanded the CHECK constraint
INSERT OR IGNORE INTO organization_memberships (id, organization_id, user_id, role, is_active, membership_version, created_at)
SELECT 'mem_' || id, company_id, id, role, is_active, 1, created_at
FROM users
WHERE company_id IS NOT NULL AND role = 'ROUTE_MANAGER';
