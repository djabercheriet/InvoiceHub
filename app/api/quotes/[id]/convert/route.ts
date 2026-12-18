import { NextRequest, NextResponse } from "next/server";
import { quoteService } from "@/lib/domain/quotes/quote.service";
import { createClient } from "@/lib/supabase/server";
import { getUserContext } from "@/lib/auth/authorization";

export async function POST(
  request: NextRequest,
  { params }: { params: Promise<{ id: string }> }
) {
  try {
    const { id } = await params;
    const context = await getUserContext();

    if (!context || (!context.isSuperAdmin &&
      (!context.companyId || !['owner', 'admin'].includes(context.role)))) {
      return NextResponse.json({ error: "Forbidden" }, { status: 403 });
    }

    const supabase = await createClient();
    const { data: quote, error: quoteError } = await supabase
      .from("quotes")
      .select("company_id")
      .eq("id", id)
      .single();

    if (quoteError || !quote) {
      return NextResponse.json({ error: "Quote not found" }, { status: 404 });
    }

    if (!context.isSuperAdmin && quote.company_id !== context.companyId) {
      return NextResponse.json({ error: "Forbidden" }, { status: 403 });
    }

    const invoice = await quoteService.convertToInvoice(id, context.userId);

    return NextResponse.json({
      message: "Quote successfully converted to invoice",
      invoiceId: invoice.id,
      invoiceNumber: invoice.invoice_number
    });
  } catch (err: any) {
    console.error("[API] Quote conversion failed:", err);
    return NextResponse.json({ error: err.message }, { status: 500 });
  }
}
