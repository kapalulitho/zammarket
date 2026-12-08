import NextAuth, { DefaultSession } from 'next-auth';
import { DefaultJWT } from 'next-auth/jwt';
import Credentials from 'next-auth/providers/credentials';
import { prisma } from '@/lib/prisma';
import { compareSync } from 'bcryptjs';
import { z } from 'zod';

interface AuthUser {
  id: string;
  email: string;
  name?: string | null;
  role: string;
  image?: string | null;
}

declare module 'next-auth' {
  interface Session {
    user: {
      id: string;
      role: string;
    } & DefaultSession['user'];
  }

  interface User extends AuthUser {
    id: string;
    email: string;
    name?: string | null;
    role: string;
    image?: string | null;
  }
}

declare module 'next-auth/jwt' {
  interface JWT extends DefaultJWT {
    id: string;
    role: string;
  }
}

export const { handlers, signIn, signOut, auth } = NextAuth({
  providers: [
    Credentials({
      name: 'credentials',
      credentials: {
        email: { label: 'Email', type: 'email' },
        password: { label: 'Password', type: 'password' },
      },
      authorize: async (credentials) => {
        console.log('Authorize called with:', credentials);
        const parsed = z
          .object({ email: z.string().email(), password: z.string().min(6) })
          .safeParse(credentials);

        if (!parsed.success) {
          console.log('Validation failed:', parsed.error);
          return null;
        }

        const { email, password } = parsed.data;
        console.log('Looking up user:', email);
        const user = await prisma.user.findUnique({ where: { email } });

        if (!user || !user.passwordHash) {
          console.log('User not found or no password hash');
          return null;
        }

        console.log('User found:', user.id);
        const isValid = compareSync(password, user.passwordHash);
        console.log('Password valid:', isValid);
        if (!isValid) return null;

        return {
          id: user.id,
          email: user.email,
          name: user.name,
          role: user.role,
          image: user.image,
        } as AuthUser;
      },
    }),
  ],
  callbacks: {
    jwt: ({ token, user }) => {
      console.log('JWT callback:', { token: !!token, user: !!user });
      if (user) {
        const authUser = user as AuthUser;
        token.id = authUser.id;
        token.role = authUser.role;
      }
      return token;
    },
    session: ({ session, token }) => {
      console.log('Session callback:', { session: !!session, token: !!token });
      if (token && session.user) {
        session.user.id = token.id;
        session.user.role = token.role;
      }
      return session;
    },
  },
  session: { strategy: 'jwt' },
  secret: process.env.NEXTAUTH_SECRET,
  debug: true,
});