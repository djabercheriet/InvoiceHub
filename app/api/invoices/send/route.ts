import { createClient } from '@/lib/supabase/server';
import { getUserContext } from '@/lib/auth/authorization';
import { sendInvoiceEmail } from '@/lib/email';
import { generateInvoicePDFBuffer } from '@/lib/pdf-server';
import { NextResponse } from 'next/server';

export async function POST(req: Request) {
  try {
    const context = await getUserContext();
    if (!context || (!context.isSuperAdmin &&
      (!context.companyId || !['owner', 'admin'].includes(context.role)))) {
      return NextResponse.json({ error: 'Forbidden' }, { status: 403 });
    }

    const body = await req.json();
    const invoiceId = typeof body.invoiceId === 'string' ? body.invoiceId : '';
    const requestedEmail = typeof body.email === 'string' ? body.email.trim() : '';

    if (!invoiceId) {
      return NextResponse.json({ error: 'Invoice ID is required' }, { status: 400 });
    }

    if (requestedEmail && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(requestedEmail)) {
      return NextResponse.json({ error: 'A valid recipient email is required' }, { status: 400 });
    }

    const supabase = await createClient();
    const { data: invoice, error } = await supabase
      .from('invoices')
      .select(`
        *,
        customers(name, email, phone, address),
        invoice_items(*, products(name, sku))
      `)
      .eq('id', invoiceId)
      .single();

    if (error || !invoice) {
      return NextResponse.json({ error: 'Invoice not found' }, { status: 404 });
    }

    if (!context.isSuperAdmin && invoice.company_id !== context.companyId) {
      return NextResponse.json({ error: 'Forbidden' }, { status: 403 });
    }

    const recipient = requestedEmail || invoice.customers?.email;
    if (!recipient) {
      return NextResponse.json({ error: 'Invoice customer has no email address' }, { status: 400 });
    }

    const pdfBuffer = await generateInvoicePDFBuffer({
      invoice,
      customer: invoice.customers,
      items: invoice.invoice_items,
      products: invoice.invoice_items.map((item: any) => item.products),
    });

    const result = await sendInvoiceEmail({
      to: recipient,
      invoiceNumber: invoice.invoice_number,
      amount: invoice.total,
      customerName: invoice.customers?.name || 'Customer',
      pdfBuffer,
    });

    if (result.success && ['draft', 'viewed'].includes(invoice.status)) {
      await supabase
        .from('invoices')
        .update({ status: 'sent', sent_at: new Date().toISOString() })
        .eq('id', invoiceId);
    }

    return NextResponse.json(result, { headers: { 'Cache-Control': 'no-store' } });
  } catch (error: any) {
    console.error('Invoice email dispatch failed:', error);
    return NextResponse.json(
      { error: 'Failed to send invoice' },
      { status: 500, headers: { 'Cache-Control': 'no-store' } },
    );
  }
}
