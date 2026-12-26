-- ============================================================================
-- 0036_van_day_controls.sql
-- Adds server-calculated settlement metadata to gst_invoices & van_settlements,
-- credit-limit exceed flagging (never dropping a bill already given to a shop),
-- and van_rejected_bills audit table to block day close until resolved.
-- ============================================================================

ALTER TABLE gst_invoices ADD COLUMN trip_id TEXT;
ALTER TABLE gst_invoices ADD COLUMN payment_mode TEXT NOT NULL DEFAULT 'CASH';
ALTER TABLE gst_invoices ADD COLUMN paid_paise INTEGER NOT NULL DEFAULT 0;
ALTER TABLE gst_invoices ADD COLUMN udhaar_paise INTEGER NOT NULL DEFAULT 0;
ALTER TABLE gst_invoices ADD COLUMN credit_limit_exceeded INTEGER NOT NULL DEFAULT 0;
ALTER TABLE gst_invoices ADD COLUMN credit_limit_flag_reason TEXT;

CREATE INDEX IF NOT EXISTS idx_gst_invoices_trip
ON gst_invoices(company_id, trip_id);

ALTER TABLE van_settlements ADD COLUMN trip_id TEXT;

CREATE TABLE IF NOT EXISTS van_rejected_bills (
    id TEXT PRIMARY KEY,
    company_id TEXT NOT NULL REFERENCES companies(id),
    trip_id TEXT,
    user_id TEXT NOT NULL,
    idempotency_key TEXT NOT NULL,
    invoice_number TEXT,
    retailer_id TEXT,
    error_code TEXT NOT NULL,
    error_message TEXT NOT NULL,
    payload_json TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN', 'CORRECTED', 'CANCELLED')),
    resolution_note TEXT,
    resolved_by TEXT,
    resolved_at INTEGER,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    UNIQUE(company_id, idempotency_key)
);

CREATE INDEX IF NOT EXISTS idx_van_rejected_bills_trip_status
ON van_rejected_bills(company_id, trip_id, status);
