-- ============================================================================
-- 0038_van_settlement_per_trip.sql
-- Changes van_settlements uniqueness from (company_id, salesperson_id, settlement_date)
-- to (company_id, trip_id) so one closed trip never blocks another trip or
-- salesman on the same day.
-- Note: uses DROP/RENAME/CREATE pattern supported by SQLite/D1.
-- ============================================================================

DROP TRIGGER IF EXISTS trg_immutable_closed_van_settlement;
DROP TRIGGER IF EXISTS trg_no_delete_closed_van_settlement;

CREATE TABLE van_settlements_new (
    id TEXT PRIMARY KEY,
    company_id TEXT NOT NULL REFERENCES companies(id),
    salesperson_id TEXT NOT NULL REFERENCES users(id),
    trip_id TEXT,
    settlement_date TEXT NOT NULL,
    loaded_qty INTEGER NOT NULL DEFAULT 0,
    sold_qty INTEGER NOT NULL DEFAULT 0,
    returned_qty INTEGER NOT NULL DEFAULT 0,
    damaged_qty INTEGER NOT NULL DEFAULT 0,
    shortage_qty INTEGER NOT NULL DEFAULT 0,
    cash_expected_paise INTEGER NOT NULL DEFAULT 0,
    cash_handed_over_paise INTEGER NOT NULL DEFAULT 0,
    cash_diff_paise INTEGER NOT NULL DEFAULT 0,
    upi_total_paise INTEGER NOT NULL DEFAULT 0,
    udhaar_total_paise INTEGER NOT NULL DEFAULT 0,
    status TEXT NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN', 'CLOSED')),
    notes TEXT,
    closed_by TEXT,
    closed_at INTEGER,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    UNIQUE(company_id, trip_id)
);

INSERT INTO van_settlements_new (
    id, company_id, salesperson_id, trip_id, settlement_date,
    loaded_qty, sold_qty, returned_qty, damaged_qty, shortage_qty,
    cash_expected_paise, cash_handed_over_paise, cash_diff_paise,
    upi_total_paise, udhaar_total_paise, status, notes,
    closed_by, closed_at, created_at, updated_at
)
SELECT
    id, company_id, salesperson_id, trip_id, settlement_date,
    loaded_qty, sold_qty, returned_qty, damaged_qty, shortage_qty,
    cash_expected_paise, cash_handed_over_paise, cash_diff_paise,
    upi_total_paise, udhaar_total_paise, status, notes,
    closed_by, closed_at, created_at, updated_at
FROM van_settlements;

DROP TABLE van_settlements;
ALTER TABLE van_settlements_new RENAME TO van_settlements;

CREATE INDEX IF NOT EXISTS idx_van_settlements_company_trip
ON van_settlements(company_id, trip_id);

CREATE INDEX IF NOT EXISTS idx_van_settlements_company_date
ON van_settlements(company_id, settlement_date);

CREATE TRIGGER trg_immutable_closed_van_settlement
BEFORE UPDATE ON van_settlements
WHEN OLD.status = 'CLOSED'
BEGIN
    SELECT RAISE(ABORT, 'SETTLEMENT_CLOSED: closed trip settlement cannot be modified');
END;

CREATE TRIGGER trg_no_delete_closed_van_settlement
BEFORE DELETE ON van_settlements
WHEN OLD.status = 'CLOSED'
BEGIN
    SELECT RAISE(ABORT, 'SETTLEMENT_CLOSED: closed trip settlement cannot be deleted');
END;
