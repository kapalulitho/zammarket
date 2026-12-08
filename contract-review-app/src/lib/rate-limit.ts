import { Ratelimit } from '@upstash/ratelimit';
import { Redis } from '@upstash/redis';

// Redis connection - uses Upstash Redis URL from environment
// For local development without Redis, rate limiting is disabled (warns but allows)
// In production (NODE_ENV=production), fail closed if Redis is not configured
const redisUrl = process.env.UPSTASH_REDIS_REST_URL;
const redisToken = process.env.UPSTASH_REDIS_REST_TOKEN;
const isProduction = process.env.NODE_ENV === 'production';

// Lazy initialization to avoid throwing during build-time module evaluation
let _redis: Redis | null = null;
let _defaultRatelimit: Ratelimit | null = null;
let _initError: Error | null = null;

function initializeRateLimit() {
  if (_redis !== null || _defaultRatelimit !== null || _initError !== null) {
    return;
  }

  if (redisUrl && redisToken) {
    try {
      _redis = new Redis({
        url: redisUrl,
        token: redisToken,
      });

      _defaultRatelimit = new Ratelimit({
        redis: _redis,
        limiter: Ratelimit.slidingWindow(10, '1 m'), // 10 requests per minute default
        analytics: true,
        prefix: 'ratelimit:contractlens',
      });
    } catch (error) {
      _initError = error instanceof Error ? error : new Error('Failed to initialize Redis');
    }
  } else if (isProduction && !process.env.NEXT_PHASE?.includes('build')) {
    // Only throw in actual production runtime, not during build
    _initError = new Error('Rate limiting required in production: UPSTASH_REDIS_REST_URL and UPSTASH_REDIS_REST_TOKEN must be configured');
  } else {
    console.warn('Rate limiting disabled: UPSTASH_REDIS_REST_URL and UPSTASH_REDIS_REST_TOKEN not configured (development mode)');
  }
}

function getRedis() {
  initializeRateLimit();
  if (_initError) throw _initError;
  return _redis;
}

function getDefaultRatelimit() {
  initializeRateLimit();
  if (_initError) throw _initError;
  return _defaultRatelimit;
}

export interface RateLimitConfig {
  limit: number;
  window: '10 s' | '1 m' | '10 m' | '1 h' | '1 d';
  prefix?: string;
}

export interface RateLimitResult {
  success: boolean;
  limit: number;
  remaining: number;
  reset: number;
  pending: number;
}

/**
 * Checks rate limit for a given identifier (IP, user ID, etc.)
 * Returns rate limit info; if rate limiting is disabled, always returns success.
 */
export async function checkRateLimit(
  identifier: string,
  config: RateLimitConfig = { limit: 10, window: '1 m' }
): Promise<RateLimitResult> {
  const redis = getRedis();
  const defaultRatelimit = getDefaultRatelimit();
  
  if (!redis || !defaultRatelimit) {
    // Rate limiting disabled - allow all requests
    return {
      success: true,
      limit: config.limit,
      remaining: config.limit,
      reset: Date.now() + 60000,
      pending: 0,
    };
  }

  // Create a new ratelimit instance with the specific config if different from default
  const customRatelimit = new Ratelimit({
    redis,
    limiter: Ratelimit.slidingWindow(config.limit, config.window),
    analytics: true,
    prefix: config.prefix || 'ratelimit:contractlens',
  });

  const result = await customRatelimit.limit(identifier);
  
  return {
    success: result.success,
    limit: result.limit,
    remaining: result.remaining,
    reset: result.reset,
    pending: typeof result.pending === 'number' ? result.pending : 0,
  };
}

/**
 * Adds rate limit headers to a NextResponse
 */
export function addRateLimitHeaders(response: Response, result: RateLimitResult): Response {
  const headers = new Headers(response.headers);
  headers.set('X-RateLimit-Limit', result.limit.toString());
  headers.set('X-RateLimit-Remaining', result.remaining.toString());
  headers.set('X-RateLimit-Reset', Math.ceil(result.reset / 1000).toString());
  return new Response(response.body, {
    status: response.status,
    statusText: response.statusText,
    headers,
  });
}

/**
 * Creates a 429 Too Many Requests response with rate limit headers
 */
export function createRateLimitResponse(result: RateLimitResult): Response {
  return new Response(JSON.stringify({ 
    error: 'Too many requests',
    message: `Rate limit exceeded. Try again after ${Math.ceil((result.reset - Date.now()) / 1000)} seconds.`,
    retryAfter: Math.ceil((result.reset - Date.now()) / 1000),
  }), {
    status: 429,
    headers: {
      'Content-Type': 'application/json',
      'X-RateLimit-Limit': result.limit.toString(),
      'X-RateLimit-Remaining': result.remaining.toString(),
      'X-RateLimit-Reset': Math.ceil(result.reset / 1000).toString(),
      'Retry-After': Math.ceil((result.reset - Date.now()) / 1000).toString(),
    },
  });
}

// Pre-configured rate limiters for different endpoints
export const rateLimiters = {
  // Strict rate limiting for auth endpoints
  auth: { limit: 5, window: '1 m' as const },
  // Moderate rate limiting for uploads
  upload: { limit: 10, window: '1 m' as const },
  // Generous rate limiting for AI analysis
  analysis: { limit: 20, window: '1 m' as const },
  // General API rate limiting
  api: { limit: 60, window: '1 m' as const },
} as const;