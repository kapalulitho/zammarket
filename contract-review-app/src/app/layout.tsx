import type { Metadata, Viewport } from 'next';
import { Geist, Geist_Mono } from 'next/font/google';
import './globals.css';
import { Providers } from '@/components/providers';
import { Toaster } from '@/components/ui/toaster';

const geistSans = Geist({
  variable: '--font-geist-sans',
  subsets: ['latin'],
});

const geistMono = Geist_Mono({
  variable: '--font-geist-mono',
  subsets: ['latin'],
});

export const metadata: Metadata = {
  title: {
    default: 'ContractLens - AI Contract Review for Small Business',
    template: '%s | ContractLens',
  },
  description: 'Upload contracts and get instant AI-powered risk analysis, plain English summaries, and negotiation tips. Protect your business without expensive legal fees.',
  keywords: ['contract review', 'AI legal', 'contract analysis', 'small business legal', 'freelancer contracts'],
  authors: [{ name: 'ContractLens' }],
  creator: 'ContractLens',
  publisher: 'ContractLens',
  robots: 'index, follow',
  openGraph: {
    type: 'website',
    locale: 'en_US',
    url: 'https://contractlens.app',
    siteName: 'ContractLens',
    title: 'ContractLens - AI Contract Review for Small Business',
    description: 'Upload contracts and get instant AI-powered risk analysis, plain English summaries, and negotiation tips.',
    images: [
      {
        url: '/og-image.png',
        width: 1200,
        height: 630,
        alt: 'ContractLens - AI Contract Review',
      },
    ],
  },
  twitter: {
    card: 'summary_large_image',
    title: 'ContractLens - AI Contract Review',
    description: 'Upload contracts and get instant AI-powered risk analysis.',
    images: ['/og-image.png'],
  },
  icons: {
    icon: '/favicon.ico',
    shortcut: '/favicon-16x16.png',
    apple: '/apple-touch-icon.png',
  },
  manifest: '/site.webmanifest',
};

export const viewport: Viewport = {
  themeColor: [
    { media: '(prefers-color-scheme: light)', color: '#ffffff' },
    { media: '(prefers-color-scheme: dark)', color: '#0f172a' },
  ],
  width: 'device-width',
  initialScale: 1,
  maximumScale: 5,
};

export default function RootLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  return (
    <html lang="en" className={`${geistSans.variable} ${geistMono.variable} h-full antialiased`}>
      <body className="min-h-full flex flex-col bg-background text-foreground">
        <Providers>
          {children}
          <Toaster />
        </Providers>
      </body>
    </html>
  );
}