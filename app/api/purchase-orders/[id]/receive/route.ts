import { NextRequest, NextResponse } from "next/server";
import { purchaseOrderService } from "@/lib/domain/purchase-orders/purchase-order.service";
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
    const { data: purchaseOrder, error: purchaseOrderError } = await supabase
      .from("purchase_orders")
      .select("company_id")
      .eq("id", id)
      .single();

    if (purchaseOrderError || !purchaseOrder) {
      return NextResponse.json({ error: "Purchase order not found" }, { status: 404 });
    }

    if (!context.isSuperAdmin && purchaseOrder.company_id !== context.companyId) {
      return NextResponse.json({ error: "Forbidden" }, { status: 403 });
    }

    const updatedPO = await purchaseOrderService.receiveOrder(id, context.userId);

    return NextResponse.json({
      message: "Purchase Order received successfully. Stock updated.",
      poId: updatedPO.id,
      status: updatedPO.status
    });
  } catch (err: any) {
    console.error("[API] PO receive failed:", err);
    return NextResponse.json({ error: err.message }, { status: 500 });
  }
}
