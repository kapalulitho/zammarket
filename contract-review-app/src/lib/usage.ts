import { prisma } from '@/lib/prisma';

export const PLAN_LIMITS = {
  FREE: { reviewsPerMonth: 3, maxPages: 10 },
  PRO: { reviewsPerMonth: 50, maxPages: 100 },
  ENTERPRISE: { reviewsPerMonth: 500, maxPages: 1000 },
} as const;

export type Plan = keyof typeof PLAN_LIMITS;

export interface UsageCheckResult {
  allowed: boolean;
  reviewsUsed: number;
  reviewsLimit: number;
  pagesUsed: number;
  pagesLimit: number;
  resetDate: Date;
  error?: string;
}

/**
 * Atomically checks usage limits and increments if allowed.
 * Uses a Prisma transaction to prevent race conditions.
 */
export async function checkAndIncrementUsage(
  userId: string,
  plan: Plan,
  pages: number
): Promise<UsageCheckResult> {
  const now = new Date();
  const monthKey = `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}`;
  const limits = PLAN_LIMITS[plan];
  const resetDate = new Date(now.getFullYear(), now.getMonth() + 1, 1);

  // Use a transaction to atomically check and increment
  const result = await prisma.$transaction(async (tx) => {
    // Lock the usage record for this user/month (or create if not exists)
    const usage = await tx.usage.upsert({
      where: { userId_month: { userId, month: monthKey } },
      update: {},
      create: {
        userId,
        month: monthKey,
        reviewsCount: 0,
        pagesProcessed: 0,
      },
    });

    const reviewsUsed = usage.reviewsCount;
    const pagesUsed = usage.pagesProcessed;

    // Check limits
    if (reviewsUsed >= limits.reviewsPerMonth) {
      return {
        allowed: false,
        reviewsUsed,
        reviewsLimit: limits.reviewsPerMonth,
        pagesUsed,
        pagesLimit: limits.maxPages,
        resetDate,
        error: `Monthly review limit reached (${limits.reviewsPerMonth} reviews/month)`,
      };
    }

    if (pagesUsed + pages > limits.maxPages) {
      return {
        allowed: false,
        reviewsUsed,
        reviewsLimit: limits.reviewsPerMonth,
        pagesUsed,
        pagesLimit: limits.maxPages,
        resetDate,
        error: `Monthly page limit reached (${limits.maxPages} pages/month)`,
      };
    }

    // Increment within the same transaction
    await tx.usage.update({
      where: { userId_month: { userId, month: monthKey } },
      data: {
        reviewsCount: { increment: 1 },
        pagesProcessed: { increment: pages },
      },
    });

    return {
      allowed: true,
      reviewsUsed: reviewsUsed + 1,
      reviewsLimit: limits.reviewsPerMonth,
      pagesUsed: pagesUsed + pages,
      pagesLimit: limits.maxPages,
      resetDate,
    };
  });

  return result;
}

/**
 * Gets current usage stats without modifying them.
 */
export async function getUsageStats(userId: string) {
  const now = new Date();
  const currentMonth = `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}`;
  const lastMonth = `${now.getFullYear()}-${String(now.getMonth()).padStart(2, '0')}`;

  const [current, previous] = await Promise.all([
    prisma.usage.findUnique({ where: { userId_month: { userId, month: currentMonth } } }),
    prisma.usage.findUnique({ where: { userId_month: { userId, month: lastMonth } } }),
  ]);

  return {
    currentMonth: current || { reviewsCount: 0, pagesProcessed: 0 },
    previousMonth: previous || { reviewsCount: 0, pagesProcessed: 0 },
  };
}