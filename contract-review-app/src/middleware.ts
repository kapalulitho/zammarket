import { auth } from '@/lib/auth';
import { NextResponse } from 'next/server';
import { checkRateLimit, createRateLimitResponse, rateLimiters } from '@/lib/rate-limit';

const protectedRoutes = ['/dashboard', '/contracts', '/settings'];
const authRoutes = ['/login', '/register'];

// Security headers
const securityHeaders = [
  { key: 'X-DNS-Prefetch-Control', value: 'on' },
  { key: 'X-Content-Type-Options', value: 'nosniff' },
  { key: 'X-Frame-Options', value: 'DENY' },
  { key: 'X-XSS-Protection', value: '1; mode=block' },
  { key: 'Referrer-Policy', value: 'strict-origin-when-cross-origin' },
  { key: 'Permissions-Policy', value: 'camera=(), microphone=(), geolocation=()' },
  { key: 'Strict-Transport-Security', value: 'max-age=31536000; includeSubDomains' },
];

// Content Security Policy
const csp = [
  "default-src 'self'",
  "script-src 'self' 'unsafe-inline' 'unsafe-eval'",
  "style-src 'self' 'unsafe-inline'",
  "img-src 'self' data: blob:",
  "font-src 'self' data:",
  "connect-src 'self'",
  "frame-ancestors 'none'",
  "base-uri 'self'",
  "form-action 'self'",
].join('; ');

function getClientIp(request: Request): string {
  const forwarded = request.headers.get('x-forwarded-for');
  if (forwarded) return forwarded.split(',')[0].trim();
  return request.headers.get('x-real-ip') || 'unknown';
}

export default auth(async (req) => {
  const isLoggedIn = !!req.auth;
  const isProtectedRoute = protectedRoutes.some(route => req.nextUrl.pathname.startsWith(route));
  const isAuthRoute = authRoutes.some(route => req.nextUrl.pathname.startsWith(route));
  const isAuthApiRoute = req.nextUrl.pathname.startsWith('/api/auth/');

  // Rate limiting for auth API endpoints (login, callback, etc.)
  if (isAuthApiRoute) {
    const clientIp = getClientIp(req);
    const rateLimitResult = await checkRateLimit(`auth:${clientIp}`, rateLimiters.auth);
    if (!rateLimitResult.success) {
      return createRateLimitResponse(rateLimitResult);
    }
  }

  if (isProtectedRoute && !isLoggedIn) {
    const callbackUrl = req.nextUrl.pathname + req.nextUrl.search;
    return NextResponse.redirect(new URL(`/login?callbackUrl=${encodeURIComponent(callbackUrl)}`, req.url));
  }

  if (isAuthRoute && isLoggedIn) {
    return NextResponse.redirect(new URL('/dashboard', req.url));
  }

  const response = NextResponse.next();
  
  // Add security headers
  securityHeaders.forEach(({ key, value }) => {
    response.headers.set(key, value);
  });
  
  // Add CSP header
  response.headers.set('Content-Security-Policy', csp);
  
  return response;
});

export const config = {
  matcher: [
    '/dashboard/:path*',
    '/contracts/:path*',
    '/settings/:path*',
    '/login',
    '/register',
    '/api/:path*',
  ],
};