import { NextResponse } from 'next/server';
import { aiService } from '@/lib/domain/ai/ai.service';
import { getUserContext } from '@/lib/auth/authorization';

export async function GET() {
  try {
    const context = await getUserContext();
    if (!context?.companyId) {
      return NextResponse.json({ error: 'Unauthorized or company unavailable' }, { status: 403 });
    }

    const advice = await aiService.getBusinessAdvice(context.companyId);
    return NextResponse.json(advice);
  } catch (error: any) {
    console.error("[AI Advisor API Error]", error);
    return NextResponse.json({ error: error.message }, { status: 500 });
  }
}
