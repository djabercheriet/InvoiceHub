import { NextResponse } from 'next/server';
import { createClient } from '@/lib/supabase/server';

export const dynamic = 'force-dynamic';

export async function GET() {
  const healthStatus: any = {
    status: 'healthy',
    timestamp: new Date().toISOString(),
    services: {
      database: 'unknown',
      email: 'unknown',
      jobs: 'unknown',
    }
  };

  try {
    // 1. Check Database
    const supabase = await createClient();
    // This RPC executes a trivial invoker-scoped query and exposes no table data.
    // It keeps health checks working in Preview without granting public table access
    // or requiring the service-role key.
    const { data: databaseHealthy, error: dbError } = await supabase.rpc('health_check');

    if (dbError || databaseHealthy !== true) {
      console.error('[Health] Database connectivity check failed:', dbError?.message || 'Health RPC returned false');
      healthStatus.services.database = 'unhealthy';
      healthStatus.status = 'degraded';
      healthStatus.error = 'Database connectivity check failed';
    } else {
      healthStatus.services.database = 'healthy';
    }

    // 2. Check Email Configuration
    const isProductionEnvironment = process.env.VERCEL_ENV
      ? process.env.VERCEL_ENV === 'production'
      : process.env.NODE_ENV === 'production';

    if (process.env.RESEND_API_KEY) {
      healthStatus.services.email = 'healthy (Resend configured)';
    } else if (isProductionEnvironment) {
      healthStatus.services.email = 'unconfigured (RESEND_API_KEY missing)';
      healthStatus.status = 'degraded';
    } else {
      healthStatus.services.email = 'healthy (Development/Ethereal fallback)';
    }

    // 3. Check Job Queue (Internal check)
    const driver = process.env.JOB_DRIVER || 'in-process';
    healthStatus.services.jobs = `healthy (${driver})`;

    const statusCode = healthStatus.status === 'healthy' ? 200 : 503;
    return NextResponse.json(healthStatus, {
      status: statusCode,
      headers: { 'Cache-Control': 'no-store' },
    });

  } catch (error: any) {
    console.error('[Health] Health route failed:', error?.message || 'Unknown error');
    return NextResponse.json({
      status: 'unhealthy',
      error: 'Health check failed',
      timestamp: new Date().toISOString(),
    }, { status: 500, headers: { 'Cache-Control': 'no-store' } });
  }
}
