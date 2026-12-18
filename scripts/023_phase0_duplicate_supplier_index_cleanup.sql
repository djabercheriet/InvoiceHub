-- Phase 0 cleanup: remove one redundant supplier company_id index.
-- Both indexes were ordinary non-constraint B-tree indexes over the same column.
-- Keep idx_suppliers_company. POS telemetry constraints/indexes are deliberately
-- not changed because external POS integrations may depend on their names.

DROP INDEX IF EXISTS public.idx_suppliers_company_id;
