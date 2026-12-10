import { NextRequest, NextResponse } from 'next/server';
import { auth } from '@/lib/auth';
import { prisma } from '@/lib/prisma';
import { storage } from '@/lib/storage';
import { checkRateLimit, createRateLimitResponse, rateLimiters } from '@/lib/rate-limit';

function getClientIp(request: NextRequest): string {
  const forwarded = request.headers.get('x-forwarded-for');
  if (forwarded) return forwarded.split(',')[0].trim();
  return request.headers.get('x-real-ip') || 'unknown';
}

export async function DELETE(request: NextRequest) {
  // Rate limiting for account deletion
  const clientIp = getClientIp(request);
  const rateLimitResult = await checkRateLimit(`account:delete:${clientIp}`, rateLimiters.auth);
  if (!rateLimitResult.success) {
    return createRateLimitResponse(rateLimitResult);
  }

  try {
    const session = await auth();
    if (!session?.user?.id) {
      return NextResponse.json({ error: 'Unauthorized' }, { status: 401 });
    }

    // Find all user's contracts to delete associated files
    const contracts = await prisma.contract.findMany({
      where: { userId: session.user.id },
      select: { filePath: true },
    });

    // Delete files from storage
    for (const contract of contracts) {
      try {
        await storage.delete(contract.filePath);
      } catch (fileError) {
        console.warn('Failed to delete contract file during account deletion:', fileError);
        // Continue with other files
      }
    }

    // Delete user and all related data (cascades via Prisma schema)
    await prisma.user.delete({
      where: { id: session.user.id },
    });

    return NextResponse.json({ success: true });
  } catch (error) {
    console.error('Account deletion error:', error);
    return NextResponse.json({ error: 'Failed to delete account' }, { status: 500 });
  }
}