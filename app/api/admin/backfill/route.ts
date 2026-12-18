import { NextResponse } from 'next/server';
import { analyticsService } from '@/lib/domain/analytics/analytics.service';
import { getUserContext } from '@/lib/auth/authorization';
// import { createClient } from '@/lib/supabase/server'; // Will be used inside service

export async function GET() {
  try {
    const context = await getUserContext();
    if (!context?.isSuperAdmin) {
      return NextResponse.json({ success: false, error: 'Forbidden' }, { status: 403 });
    }

    console.log('[Admin] Triggering Analytics Backfill...');
    await analyticsService.backfillAllCompanies();
    return NextResponse.json({ success: true, message: 'Backfill completed' });
  } catch (error: any) {
    return NextResponse.json({ success: false, error: error.message }, { status: 500 });
  }
}
