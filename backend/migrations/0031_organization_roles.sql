-- 0031_organization_roles.sql
-- Minimal organization-scoped Role Manager CRUD table for Routidrow.
-- Preserves all existing users, organization_memberships, and role_permissions rows.

CREATE TABLE IF NOT EXISTS organization_roles (
    id TEXT PRIMARY KEY,
    company_id TEXT NOT NULL,
    code TEXT NOT NULL,
    name TEXT NOT NULL,
    description TEXT,
    is_system INTEGER NOT NULL DEFAULT 0,
    is_active INTEGER NOT NULL DEFAULT 1,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    UNIQUE(company_id, code),
    FOREIGN KEY (company_id) REFERENCES companies(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_org_roles_company ON organization_roles(company_id, is_active);
