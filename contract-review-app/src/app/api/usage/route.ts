import { NextRequest, NextResponse } from 'next/server';
import { auth } from '@/lib/auth';
import { getUsageStats } from '@/lib/usage';
import { PLAN_LIMITS } from '@/lib/usage';
import { checkRateLimit, createRateLimitResponse, rateLimiters } from '@/lib/rate-limit';

function getClientIp(request: NextRequest): string {
  const forwarded = request.headers.get('x-forwarded-for');
  if (forwarded) return forwarded.split(',')[0].trim();
  return request.headers.get('x-real-ip') || 'unknown';
}

export async function GET(request: NextRequest) {
  // Rate limiting for usage stats
  const clientIp = getClientIp(request);
  const rateLimitResult = await checkRateLimit(`usage:${clientIp}`, rateLimiters.api);
  if (!rateLimitResult.success) {
    return createRateLimitResponse(rateLimitResult);
  }

  try {
    const session = await auth();
    if (!session?.user?.id) {
      return NextResponse.json({ error: 'Unauthorized' }, { status: 401 });
    }

    const stats = await getUsageStats(session.user.id);
    const limits = PLAN_LIMITS[session.user.role as keyof typeof PLAN_LIMITS] || PLAN_LIMITS.FREE;

    return NextResponse.json({
      current: stats.currentMonth,
      previous: stats.previousMonth,
      limits,
      plan: session.user.role,
    });
  } catch (error) {
    console.error('Usage fetch error:', error);
    return NextResponse.json({ error: 'Failed to fetch usage' }, { status: 500 });
  }
}