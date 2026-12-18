-- Phase 0 supporting indexes for missing foreign-key coverage.
-- Non-destructive: add only supporting B-tree indexes. No existing indexes,
-- including POS telemetry and licensing indexes, are dropped or renamed.

CREATE INDEX IF NOT EXISTS idx_customers_auth_user_id
  ON public.customers (auth_user_id);
CREATE INDEX IF NOT EXISTS idx_expenses_created_by
  ON public.expenses (created_by);
CREATE INDEX IF NOT EXISTS idx_invoice_items_company_id
  ON public.invoice_items (company_id);
CREATE INDEX IF NOT EXISTS idx_invoices_created_by
  ON public.invoices (created_by);
CREATE INDEX IF NOT EXISTS idx_licenses_company_id
  ON public.licenses (company_id);
CREATE INDEX IF NOT EXISTS idx_payments_company_id
  ON public.payments (company_id);
CREATE INDEX IF NOT EXISTS idx_payments_created_by
  ON public.payments (created_by);
CREATE INDEX IF NOT EXISTS idx_payments_customer_id
  ON public.payments (customer_id);
CREATE INDEX IF NOT EXISTS idx_purchase_order_items_product_id
  ON public.purchase_order_items (product_id);
CREATE INDEX IF NOT EXISTS idx_purchase_orders_created_by
  ON public.purchase_orders (created_by);
CREATE INDEX IF NOT EXISTS idx_quote_items_product_id
  ON public.quote_items (product_id);
CREATE INDEX IF NOT EXISTS idx_quotes_created_by
  ON public.quotes (created_by);
