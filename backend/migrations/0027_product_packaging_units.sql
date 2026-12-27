-- 0027_product_packaging_units.sql
-- RouteFlow Phase C: Master Packaging Units & Conversion Hierarchy

CREATE TABLE IF NOT EXISTS product_units (
    id TEXT PRIMARY KEY,
    organization_id TEXT NOT NULL,
    product_id TEXT NOT NULL,
    unit_name TEXT NOT NULL,
    multiplier_to_base INTEGER NOT NULL,
    is_base_unit INTEGER NOT NULL DEFAULT 0,
    allow_loose_sale INTEGER NOT NULL DEFAULT 1,
    can_buy INTEGER NOT NULL DEFAULT 1,
    can_sell INTEGER NOT NULL DEFAULT 1,
    price_paise INTEGER NOT NULL,
    mrp_paise INTEGER,
    created_at INTEGER NOT NULL,
    FOREIGN KEY (organization_id) REFERENCES companies(id),
    FOREIGN KEY (product_id) REFERENCES products(id),
    CONSTRAINT unq_org_prod_unit UNIQUE (organization_id, product_id, unit_name)
);
