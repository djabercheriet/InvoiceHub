-- Phase 0A: Token-scoped public invoice access.
-- Applied to the shared Supabase project as phase0_public_invoice_access_rpcs.
-- The portal should use these RPCs before direct invoice-table grants are revoked.

CREATE OR REPLACE FUNCTION public.get_public_invoice_by_token(p_token uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT pg_catalog.jsonb_build_object(
    'id', i.id,
    'invoice_number', i.invoice_number,
    'status', i.status,
    'issue_date', i.issue_date,
    'due_date', i.due_date,
    'subtotal', i.subtotal,
    'tax_amount', i.tax_amount,
    'discount_amount', i.discount_amount,
    'total', i.total,
    'notes', i.notes,
    'currency', i.currency,
    'tax_rate', i.tax_rate,
    'exchange_rate', i.exchange_rate,
    'base_currency_total', i.base_currency_total,
    'invoice_type', i.invoice_type,
    'sent_at', i.sent_at,
    'viewed_at', i.viewed_at,
    'customers', CASE
      WHEN c.id IS NULL THEN NULL
      ELSE pg_catalog.jsonb_build_object(
        'name', c.name,
        'email', c.email,
        'phone', c.phone,
        'address', c.address
      )
    END,
    'invoice_items', COALESCE(
      (
        SELECT pg_catalog.jsonb_agg(
          pg_catalog.jsonb_build_object(
            'id', ii.id,
            'designation', COALESCE(ii.designation, ii.description),
            'description', ii.description,
            'quantity', ii.quantity,
            'unit_price', ii.unit_price,
            'total', ii.total,
            'unit_type', ii.unit_type,
            'products', CASE
              WHEN p.id IS NULL THEN NULL
              ELSE pg_catalog.jsonb_build_object('name', p.name, 'sku', p.sku)
            END
          )
          ORDER BY ii.created_at, ii.id
        )
        FROM public.invoice_items AS ii
        LEFT JOIN public.products AS p
          ON p.id = ii.product_id
         AND p.company_id = i.company_id
        WHERE ii.invoice_id = i.id
      ),
      '[]'::jsonb
    )
  )
  FROM public.invoices AS i
  LEFT JOIN public.customers AS c
    ON c.id = i.customer_id
   AND c.company_id = i.company_id
  WHERE i.public_token = p_token
  LIMIT 1;
$function$;

CREATE OR REPLACE FUNCTION public.mark_public_invoice_viewed_by_token(p_token uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_invoice_id uuid;
BEGIN
  UPDATE public.invoices AS i
     SET status = 'viewed',
         viewed_at = COALESCE(i.viewed_at, pg_catalog.now()),
         updated_at = pg_catalog.now()
   WHERE i.public_token = p_token
     AND i.status IN ('draft', 'sent')
  RETURNING i.id INTO v_invoice_id;

  RETURN pg_catalog.jsonb_build_object('updated', v_invoice_id IS NOT NULL);
END;
$function$;

REVOKE ALL ON FUNCTION public.get_public_invoice_by_token(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.mark_public_invoice_viewed_by_token(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_invoice_by_token(uuid) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.mark_public_invoice_viewed_by_token(uuid) TO anon, authenticated, service_role;
