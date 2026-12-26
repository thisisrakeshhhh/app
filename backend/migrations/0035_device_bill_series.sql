-- ============================================================================
-- 0035_device_bill_series.sql
-- Server-assigned, unique per-company device invoice series (e.g., V1, V2, ...).
-- Eliminates hard-coded 'A1' series so offline billing never collides across devices.
-- ============================================================================

CREATE TABLE IF NOT EXISTS device_bill_series (
    id TEXT PRIMARY KEY,
    company_id TEXT NOT NULL REFERENCES companies(id),
    device_id TEXT NOT NULL,
    series_code TEXT NOT NULL CHECK (length(series_code) BETWEEN 1 AND 4),
    assigned_by TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    UNIQUE(company_id, device_id),
    UNIQUE(company_id, series_code)
);
