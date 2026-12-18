import { NextResponse } from 'next/server';
import { analyticsService } from '@/lib/domain/analytics/analytics.service';
import { getUserContext } from '@/lib/auth/authorization';

export async function GET(request: Request) {
  const { searchParams } = new URL(request.url);
  const companyId = searchParams.get('companyId');

  if (!companyId) {
    return NextResponse.json({ error: 'Company ID is required' }, { status: 400 });
  }

  try {
    const context = await getUserContext();
    if (!context || (!context.isSuperAdmin && context.companyId !== companyId)) {
      return NextResponse.json({ error: 'Forbidden' }, { status: 403 });
    }

    const data = await analyticsService.getRevenueTrend(companyId);
    return NextResponse.json({ data });
  } catch (error: any) {
    return NextResponse.json({ error: error.message }, { status: 500 });
  }
}
