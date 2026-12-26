-- ============================================================================
-- 0037_receipt_trip_and_mode.sql
-- Tags retailer_ledgers receipts with trip_id and payment_mode so daily van
-- settlement counts cash udhaar receipts once in cashExpectedPaise and keeps
-- UPI receipts strictly separate.
-- ============================================================================

ALTER TABLE retailer_ledgers ADD COLUMN trip_id TEXT;
ALTER TABLE retailer_ledgers ADD COLUMN payment_mode TEXT;

CREATE INDEX IF NOT EXISTS idx_retailer_ledgers_trip_mode
ON retailer_ledgers(company_id, trip_id, entry_type, payment_mode);
