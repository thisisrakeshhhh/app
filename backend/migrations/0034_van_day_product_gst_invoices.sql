-- ============================================================================
-- 0034_van_day_product_gst_invoices.sql
-- Adds HSN/GST/cess fields to products (NO silent default rate!),
-- company GST/UPI settings, immutable GST invoice tables, and van settlements.
-- ============================================================================

-- 1. Product Master tax columns (NULL = not configured = CANNOT be billed)
ALTER TABLE products ADD COLUMN hsn_code TEXT;
ALTER TABLE products ADD COLUMN gst_rate_bps INTEGER;
ALTER TABLE products ADD COLUMN cess_rate_bps INTEGER NOT NULL DEFAULT 0;

-- 2. Company GST & UPI billing settings (default: selling price includes GST)
ALTER TABLE companies ADD COLUMN gst_inclusive INTEGER NOT NULL DEFAULT 1;
ALTER TABLE companies ADD COLUMN gstin TEXT;
ALTER TABLE companies ADD COLUMN state_code TEXT;
ALTER TABLE companies ADD COLUMN upi_id TEXT;
ALTER TABLE companies ADD COLUMN legal_name TEXT;
ALTER TABLE companies ADD COLUMN business_address TEXT;

-- 3. Order line tax snapshots (stored permanently per line at billing time; hsn_code added in 0019)
ALTER TABLE order_items ADD COLUMN gst_rate_bps INTEGER;
ALTER TABLE order_items ADD COLUMN cess_rate_bps INTEGER NOT NULL DEFAULT 0;
ALTER TABLE order_items ADD COLUMN unit_name TEXT;
ALTER TABLE order_items ADD COLUMN taxable_paise INTEGER;
ALTER TABLE order_items ADD COLUMN cgst_paise INTEGER NOT NULL DEFAULT 0;
ALTER TABLE order_items ADD COLUMN sgst_paise INTEGER NOT NULL DEFAULT 0;
ALTER TABLE order_items ADD COLUMN igst_paise INTEGER NOT NULL DEFAULT 0;
ALTER TABLE order_items ADD COLUMN cess_paise INTEGER NOT NULL DEFAULT 0;
ALTER TABLE order_items ADD COLUMN line_total_paise INTEGER;

-- 4. Immutable GST Invoices (unique per company + financial_year + invoice_number, <= 16 chars)
CREATE TABLE IF NOT EXISTS gst_invoices (
    id TEXT PRIMARY KEY,
    company_id TEXT NOT NULL REFERENCES companies(id),
    invoice_number TEXT NOT NULL CHECK (length(invoice_number) BETWEEN 1 AND 16),
    financial_year TEXT NOT NULL,
    device_series TEXT NOT NULL,
    sequence_no INTEGER NOT NULL,
    order_id TEXT,
    doc_type TEXT NOT NULL DEFAULT 'INVOICE' CHECK (doc_type IN ('INVOICE', 'CREDIT_NOTE')),
    original_invoice_id TEXT REFERENCES gst_invoices(id),
    invoice_date INTEGER NOT NULL,
    seller_name TEXT NOT NULL,
    seller_gstin TEXT,
    seller_state_code TEXT,
    seller_address TEXT,
    buyer_id TEXT NOT NULL,
    buyer_name TEXT NOT NULL,
    buyer_gstin TEXT,
    buyer_state_code TEXT,
    buyer_address TEXT,
    is_inter_state INTEGER NOT NULL DEFAULT 0,
    prices_include_gst INTEGER NOT NULL DEFAULT 1,
    taxable_paise INTEGER NOT NULL,
    cgst_paise INTEGER NOT NULL DEFAULT 0,
    sgst_paise INTEGER NOT NULL DEFAULT 0,
    igst_paise INTEGER NOT NULL DEFAULT 0,
    cess_paise INTEGER NOT NULL DEFAULT 0,
    round_off_paise INTEGER NOT NULL DEFAULT 0,
    total_paise INTEGER NOT NULL,
    status TEXT NOT NULL DEFAULT 'ISSUED' CHECK (status IN ('ISSUED', 'CANCELLED')),
    cancel_reason TEXT,
    created_by TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    UNIQUE(company_id, financial_year, invoice_number)
);

CREATE INDEX IF NOT EXISTS idx_gst_invoices_company_date
ON gst_invoices(company_id, invoice_date);

CREATE TABLE IF NOT EXISTS gst_invoice_lines (
    id TEXT PRIMARY KEY,
    invoice_id TEXT NOT NULL REFERENCES gst_invoices(id) ON DELETE RESTRICT,
    company_id TEXT NOT NULL REFERENCES companies(id),
    product_id TEXT NOT NULL,
    product_name TEXT NOT NULL,
    hsn_code TEXT NOT NULL,
    gst_rate_bps INTEGER NOT NULL,
    cess_rate_bps INTEGER NOT NULL DEFAULT 0,
    quantity INTEGER NOT NULL CHECK (quantity > 0),
    free_quantity INTEGER NOT NULL DEFAULT 0,
    unit_name TEXT NOT NULL,
    rate_paise INTEGER NOT NULL,
    taxable_paise INTEGER NOT NULL,
    cgst_paise INTEGER NOT NULL DEFAULT 0,
    sgst_paise INTEGER NOT NULL DEFAULT 0,
    igst_paise INTEGER NOT NULL DEFAULT 0,
    cess_paise INTEGER NOT NULL DEFAULT 0,
    total_paise INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_gst_invoice_lines_invoice
ON gst_invoice_lines(invoice_id);

-- Prevent editing saved invoice amounts or metadata; only ISSUED -> CANCELLED transition allowed.
CREATE TRIGGER IF NOT EXISTS trg_immutable_gst_invoices
BEFORE UPDATE ON gst_invoices
WHEN OLD.status = 'CANCELLED'
  OR NEW.status != 'CANCELLED'
  OR OLD.id IS NOT NEW.id
  OR OLD.company_id IS NOT NEW.company_id
  OR OLD.invoice_number IS NOT NEW.invoice_number
  OR OLD.financial_year IS NOT NEW.financial_year
  OR OLD.device_series IS NOT NEW.device_series
  OR OLD.sequence_no IS NOT NEW.sequence_no
  OR OLD.order_id IS NOT NEW.order_id
  OR OLD.doc_type IS NOT NEW.doc_type
  OR OLD.original_invoice_id IS NOT NEW.original_invoice_id
  OR OLD.invoice_date IS NOT NEW.invoice_date
  OR OLD.seller_name IS NOT NEW.seller_name
  OR OLD.seller_gstin IS NOT NEW.seller_gstin
  OR OLD.seller_state_code IS NOT NEW.seller_state_code
  OR OLD.seller_address IS NOT NEW.seller_address
  OR OLD.buyer_id IS NOT NEW.buyer_id
  OR OLD.buyer_name IS NOT NEW.buyer_name
  OR OLD.buyer_gstin IS NOT NEW.buyer_gstin
  OR OLD.buyer_state_code IS NOT NEW.buyer_state_code
  OR OLD.buyer_address IS NOT NEW.buyer_address
  OR OLD.is_inter_state IS NOT NEW.is_inter_state
  OR OLD.prices_include_gst IS NOT NEW.prices_include_gst
  OR OLD.taxable_paise IS NOT NEW.taxable_paise
  OR OLD.cgst_paise IS NOT NEW.cgst_paise
  OR OLD.sgst_paise IS NOT NEW.sgst_paise
  OR OLD.igst_paise IS NOT NEW.igst_paise
  OR OLD.cess_paise IS NOT NEW.cess_paise
  OR OLD.round_off_paise IS NOT NEW.round_off_paise
  OR OLD.total_paise IS NOT NEW.total_paise
  OR OLD.created_by IS NOT NEW.created_by
  OR OLD.created_at IS NOT NEW.created_at
BEGIN
    SELECT RAISE(ABORT, 'INVOICE_IMMUTABLE: saved invoices cannot be edited; use cancel or credit note');
END;

CREATE TRIGGER IF NOT EXISTS trg_no_delete_gst_invoices
BEFORE DELETE ON gst_invoices
BEGIN
    SELECT RAISE(ABORT, 'INVOICE_IMMUTABLE: saved invoices cannot be deleted; use cancel or credit note');
END;

CREATE TRIGGER IF NOT EXISTS trg_immutable_gst_invoice_lines_update
BEFORE UPDATE ON gst_invoice_lines
BEGIN
    SELECT RAISE(ABORT, 'INVOICE_LINE_IMMUTABLE: saved invoice lines cannot be edited');
END;

CREATE TRIGGER IF NOT EXISTS trg_no_delete_gst_invoice_lines
BEFORE DELETE ON gst_invoice_lines
BEGIN
    SELECT RAISE(ABORT, 'INVOICE_LINE_IMMUTABLE: saved invoice lines cannot be deleted');
END;

-- 5. Daily van settlement per salesman (locked once status = 'CLOSED')
CREATE TABLE IF NOT EXISTS van_settlements (
    id TEXT PRIMARY KEY,
    company_id TEXT NOT NULL REFERENCES companies(id),
    salesperson_id TEXT NOT NULL REFERENCES users(id),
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
    UNIQUE(company_id, salesperson_id, settlement_date)
);

CREATE TRIGGER IF NOT EXISTS trg_immutable_closed_van_settlement
BEFORE UPDATE ON van_settlements
WHEN OLD.status = 'CLOSED'
BEGIN
    SELECT RAISE(ABORT, 'SETTLEMENT_CLOSED: closed day settlement cannot be modified');
END;

CREATE TRIGGER IF NOT EXISTS trg_no_delete_closed_van_settlement
BEFORE DELETE ON van_settlements
WHEN OLD.status = 'CLOSED'
BEGIN
    SELECT RAISE(ABORT, 'SETTLEMENT_CLOSED: closed day settlement cannot be deleted');
END;
