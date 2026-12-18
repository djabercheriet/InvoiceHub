import { NextResponse } from 'next/server';
import { analyticsService } from '@/lib/domain/analytics/analytics.service';
import { aiService } from '@/lib/domain/ai/ai.service';
import { getUserContext } from '@/lib/auth/authorization';

export async function GET() {
  try {
    const context = await getUserContext();
    if (!context?.companyId) {
      return NextResponse.json({ error: 'Unauthorized or company unavailable' }, { status: 403 });
    }

    // 1. Fetch Historical Trend
    const trendData = await analyticsService.getRevenueTrend(context.companyId);
    
    // 2. Predict Future Data
    let forecast: any[] = [];
    if (trendData && trendData.length >= 2) {
      forecast = await aiService.getForecast(trendData);
    }
    
    return NextResponse.json(forecast || []);
  } catch (error: any) {
    console.error("[AI Forecast API Error]", error);
    return NextResponse.json({ error: error.message }, { status: 500 });
  }
}
