import { NextRequest, NextResponse } from 'next/server';
import { createClient } from '@/lib/supabase/server';
import { getUserContext } from '@/lib/auth/authorization';
import { enqueue } from '@/lib/jobs/queue';

export async function POST(
  _req: NextRequest,
  { params }: { params: Promise<{ id: string }> },
) {
  try {
    const context = await getUserContext();
    if (!context || (!context.isSuperAdmin &&
      (!context.companyId || !['owner', 'admin'].includes(context.role)))) {
      return NextResponse.json({ error: 'Forbidden' }, { status: 403 });
    }

    const { id } = await params;
    if (!id) {
      return NextResponse.json({ error: 'Invoice ID is required' }, { status: 400 });
    }

    const supabase = await createClient();
    const { data: invoice, error } = await supabase
      .from('invoices')
      .select('id, company_id, created_by')
      .eq('id', id)
      .single();

    if (error || !invoice) {
      return NextResponse.json({ error: 'Invoice not found' }, { status: 404 });
    }

    if (!context.isSuperAdmin && invoice.company_id !== context.companyId) {
      return NextResponse.json({ error: 'Forbidden' }, { status: 403 });
    }

    await enqueue('INVOICE_PROCESS', {
      invoiceId: invoice.id,
      companyId: invoice.company_id,
      userId: invoice.created_by,
      shouldSendEmail: true,
    });

    return NextResponse.json(
      { success: true, message: 'Invoice dispatch queued.' },
      { status: 202, headers: { 'Cache-Control': 'no-store' } },
    );
  } catch (error: any) {
    console.error('[INVOICE_DISPATCH_ERROR]', error);
    return NextResponse.json(
      { error: 'Failed to queue invoice dispatch' },
      { status: 500, headers: { 'Cache-Control': 'no-store' } },
    );
  }
}
