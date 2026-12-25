-- ============================================================================
-- 0033_route_visit_schedules.sql
-- Persistent weekly/recurring shop visit schedules per planned route.
-- Timezone convention: organization timezone (defaults to Asia/Kolkata).
-- ============================================================================

CREATE TABLE IF NOT EXISTS route_shop_schedules (
    id TEXT PRIMARY KEY,
    company_id TEXT NOT NULL REFERENCES companies(id),
    route_id TEXT NOT NULL REFERENCES planned_routes(id) ON DELETE CASCADE,
    retailer_id TEXT NOT NULL REFERENCES retailers(id),
    day_of_week TEXT NOT NULL CHECK (day_of_week IN ('MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN')),
    frequency TEXT NOT NULL DEFAULT 'WEEKLY' CHECK (frequency IN ('DAILY', 'WEEKLY', 'BIWEEKLY', 'MONTHLY')),
    is_active INTEGER NOT NULL DEFAULT 1,
    created_by TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    UNIQUE(company_id, route_id, retailer_id, day_of_week)
);

CREATE INDEX IF NOT EXISTS idx_route_shop_schedules_route_day
ON route_shop_schedules(company_id, route_id, day_of_week, is_active);

CREATE INDEX IF NOT EXISTS idx_route_shop_schedules_retailer
ON route_shop_schedules(company_id, retailer_id, is_active);
