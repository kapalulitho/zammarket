import Link from 'next/link';
import { Button } from '@/components/ui/button';
import { Card, CardContent, CardFooter, CardHeader, CardTitle } from '@/components/ui/card';
import { Badge } from '@/components/ui/badge';
import { Check, X, Shield, FileText, Crown, ArrowRight } from 'lucide-react';

const plans = [
  {
    name: 'Free',
    description: 'Perfect for occasional contract reviews',
    price: '$0',
    period: '/month',
    features: [
      { name: '3 contract reviews/month', included: true },
      { name: 'Up to 10 pages per contract', included: true },
      { name: 'AI risk analysis & scoring', included: true },
      { name: 'Plain English summaries', included: true },
      { name: 'Key findings & red flags', included: true },
      { name: 'Negotiation tips', included: true },
      { name: 'Export reports (PDF)', included: false },
      { name: 'Priority processing', included: false },
      { name: 'API access', included: false },
      { name: 'Team collaboration', included: false },
      { name: 'Custom clause library', included: false },
      { name: 'Dedicated support', included: false },
    ],
    cta: 'Start Free',
    variant: 'outline' as const,
    popular: false,
  },
  {
    name: 'Pro',
    description: 'For freelancers and small businesses',
    price: '$49',
    period: '/month',
    features: [
      { name: '50 contract reviews/month', included: true },
      { name: 'Up to 100 pages per contract', included: true },
      { name: 'AI risk analysis & scoring', included: true },
      { name: 'Plain English summaries', included: true },
      { name: 'Key findings & red flags', included: true },
      { name: 'Negotiation tips', included: true },
      { name: 'Export reports (PDF)', included: true },
      { name: 'Priority processing', included: true },
      { name: 'API access', included: false },
      { name: 'Team collaboration (up to 5)', included: true },
      { name: 'Custom clause library', included: true },
      { name: 'Email support', included: true },
    ],
    cta: 'Get Started',
    variant: 'default' as const,
    popular: true,
  },
  {
    name: 'Enterprise',
    description: 'For agencies and larger teams',
    price: '$199',
    period: '/month',
    features: [
      { name: '500 contract reviews/month', included: true },
      { name: 'Up to 1,000 pages per contract', included: true },
      { name: 'AI risk analysis & scoring', included: true },
      { name: 'Plain English summaries', included: true },
      { name: 'Key findings & red flags', included: true },
      { name: 'Negotiation tips', included: true },
      { name: 'Export reports (PDF)', included: true },
      { name: 'Priority processing', included: true },
      { name: 'API access', included: true },
      { name: 'Unlimited team members', included: true },
      { name: 'Custom clause library', included: true },
      { name: 'Dedicated support + SLA', included: true },
      { name: 'Custom integrations', included: true },
      { name: 'On-premise deployment option', included: true },
      { name: 'Audit logs & compliance', included: true },
    ],
    cta: 'Contact Sales',
    variant: 'outline' as const,
    popular: false,
  },
];

const faq = [
  {
    q: 'What counts as a contract review?',
    a: 'Each time you upload a contract and receive a complete AI analysis with risk score, summary, findings, and negotiation tips.',
  },
  {
    q: 'Can I upgrade or downgrade anytime?',
    a: 'Yes, you can change your plan at any time. Upgrades take effect immediately, downgrades at the end of your billing cycle.',
  },
  {
    q: 'Is my contract data secure?',
    a: 'Absolutely. We use bank-grade encryption (AES-256 at rest, TLS 1.3 in transit). Contracts are deleted after analysis unless you choose to save them. We never train on your data.',
  },
  {
    q: 'What file formats are supported?',
    a: 'PDF, DOCX, TXT, and Markdown files up to 10MB each.',
  },
  {
    q: 'Do you offer annual billing?',
    a: 'Yes! Annual plans get 20% off. Pro annual is $470/year ($39/mo), Enterprise annual is $1,910/year ($159/mo).',
  },
  {
    q: 'Can I cancel anytime?',
    a: 'Yes, cancel anytime from your settings. You\'ll keep access until the end of your billing period. No questions asked.',
  },
];

export default function PricingPage() {
  return (
    <div className="flex flex-col min-h-screen">
      <header className="border-b bg-background/95 backdrop-blur supports-[backdrop-filter]:bg-background/60 sticky top-0 z-50">
        <div className="container mx-auto flex h-16 items-center justify-between px-4">
          <Link href="/" className="flex items-center gap-2 font-bold text-xl">
            <Shield className="h-6 w-6 text-primary" />
            <span>ContractLens</span>
          </Link>
          <nav className="hidden md:flex items-center gap-6">
            <Link href="/pricing" className="text-sm font-medium text-primary">Pricing</Link>
            <Link href="#features" className="text-sm font-medium text-muted-foreground hover:text-foreground">Features</Link>
            <Link href="/login" className="text-sm font-medium text-muted-foreground hover:text-foreground">Sign In</Link>
            <Link href="/register">
              <Button size="sm">Get Started</Button>
            </Link>
          </nav>
        </div>
      </header>

      <main className="flex-1">
        <section className="py-20 text-center">
          <div className="container mx-auto px-4">
            <Badge variant="secondary" className="mb-6 inline-flex items-center gap-2">
              <Crown className="h-3 w-3" />
              Save 20% with annual billing
            </Badge>
            <h1 className="text-4xl font-bold tracking-tight sm:text-5xl md:text-6xl mb-6">
              Simple, Transparent{' '}
              <span className="text-primary">Pricing</span>
            </h1>
            <p className="text-lg text-muted-foreground max-w-2xl mx-auto">
              No hidden fees. No long-term contracts. Cancel anytime. 
              All plans include our core AI analysis engine.
            </p>
          </div>
        </section>

        <section className="py-10">
          <div className="container mx-auto px-4">
            <div className="grid md:grid-cols-3 gap-6 max-w-6xl mx-auto">
              {plans.map((plan) => (
                <Card key={plan.name} className={`relative flex flex-col ${plan.popular ? 'border-primary ring-2 ring-primary' : ''}`}>
                  {plan.popular && (
                    <div className="absolute -top-3 left-1/2 -translate-x-1/2">
                      <Badge variant="default" className="px-3 py-1 text-xs">
                        Most Popular
                      </Badge>
                    </div>
                  )}
                  <CardHeader className="text-center pb-4">
                    <CardTitle>{plan.name}</CardTitle>
                    <p className="text-sm text-muted-foreground mt-1">{plan.description}</p>
                    <div className="mt-4 flex items-baseline justify-center gap-1">
                      <span className="text-4xl font-bold">{plan.price}</span>
                      <span className="text-muted-foreground">{plan.period}</span>
                    </div>
                    {plan.name === 'Enterprise' && (
                      <p className="mt-2 text-sm text-muted-foreground">Custom pricing available for larger volumes</p>
                    )}
                  </CardHeader>
                  <CardContent className="flex-1">
                    <ul className="space-y-3">
                      {plan.features.map((feature) => (
                        <li key={feature.name} className="flex items-start gap-3 text-sm">
                          {feature.included ? (
                            <Check className="h-5 w-5 text-success flex-shrink-0 mt-0.5" />
                          ) : (
                            <X className="h-5 w-5 text-muted-foreground/50 flex-shrink-0 mt-0.5" />
                          )}
                          <span className={feature.included ? 'text-foreground' : 'text-muted-foreground/50'}>
                            {feature.name}
                          </span>
                        </li>
                      ))}
                    </ul>
                  </CardContent>
                  <CardFooter className="pt-0">
                    <Link href={plan.name === 'Enterprise' ? '/contact' : '/register'}>
                      <Button 
                        variant={plan.variant} 
                        className="w-full" 
                        size="lg"
                      >
                        {plan.cta}
                        {plan.cta !== 'Contact Sales' && <ArrowRight className="h-4 w-4 ml-2" />}
                      </Button>
                    </Link>
                  </CardFooter>
                </Card>
              ))}
            </div>
          </div>
        </section>

        <section className="py-20 bg-muted/30">
          <div className="container mx-auto px-4">
            <h2 className="text-3xl font-bold text-center mb-12">Frequently Asked Questions</h2>
            <div className="max-w-3xl mx-auto space-y-4">
              {faq.map((item, i) => (
                <Card key={i}>
                  <CardContent className="pt-6">
                    <div className="flex items-start gap-4">
                      <div className="flex-1">
                        <h3 className="font-semibold">{item.q}</h3>
                        <p className="mt-1 text-muted-foreground">{item.a}</p>
                      </div>
                    </div>
                  </CardContent>
                </Card>
              ))}
            </div>
          </div>
        </section>

        <section className="py-20">
          <div className="container mx-auto px-4 text-center">
            <h2 className="text-3xl font-bold tracking-tight sm:text-4xl mb-4">
              Still not sure? Try free first.
            </h2>
            <p className="text-lg text-muted-foreground mb-8 max-w-2xl mx-auto">
              Get 3 free contract reviews per month. No credit card required. 
              Upgrade when you&apos;re ready.
            </p>
            <Link href="/register">
              <Button size="lg" className="gap-2">
                <FileText className="h-4 w-4" />
                Start Free Analysis
              </Button>
            </Link>
          </div>
        </section>
      </main>

      <footer className="border-t bg-muted/30 py-8">
        <div className="container mx-auto px-4 text-center text-sm text-muted-foreground">
          <p>© {new Date().getFullYear()} ContractLens. All rights reserved.</p>
          <p className="mt-1">Not legal advice. Consult an attorney for legal decisions.</p>
        </div>
      </footer>
    </div>
  );
}