import Link from 'next/link';
import { Button } from '@/components/ui/button';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { Badge } from '@/components/ui/badge';
import { 
  FileText, Shield, Brain, Zap, DollarSign, Clock, 
  CheckCircle, ArrowRight, Upload, Search, AlertTriangle,
  Users, Lock, Scale
} from 'lucide-react';

const features = [
  {
    icon: Brain,
    title: 'AI-Powered Analysis',
    description: 'Advanced GPT-4o analyzes your contracts clause-by-clause, identifying risks that human reviewers might miss.',
  },
  {
    icon: Shield,
    title: 'Risk Scoring',
    description: 'Get an overall safety score (0-100) and risk level (Low/Medium/High/Critical) for instant decision-making.',
  },
  {
    icon: Search,
    title: 'Plain English Summaries',
    description: 'Complex legalese translated into clear, actionable language you can actually understand.',
  },
  {
    icon: AlertTriangle,
    title: 'Key Findings & Red Flags',
    description: 'Automatically surfaces problematic clauses: indemnification, auto-renewal, non-compete, IP ownership, and more.',
  },
  {
    icon: DollarSign,
    title: 'Negotiation Tips',
    description: 'Specific, practical suggestions for redlining and negotiating better terms - written by contract attorneys.',
  },
  {
    icon: Clock,
    title: 'Minutes, Not Days',
    description: 'Upload a contract and get comprehensive analysis in under 60 seconds. No scheduling, no hourly fees.',
  },
];

const supportedContracts = [
  'Service Agreements',
  'NDAs & Confidentiality',
  'Freelancer/Contractor Agreements',
  'SaaS Terms of Service',
  'Partnership Agreements',
  'Vendor/Supplier Contracts',
  'Employment Offer Letters',
  'Licensing Agreements',
  'Consulting Agreements',
  'Master Service Agreements (MSA)',
];

const stats = [
  { value: '94%', label: 'Accuracy vs. Senior Attorneys' },
  { value: '< 60s', label: 'Average Analysis Time' },
  { value: '$49/mo', label: 'vs. $300+/hr Legal Fees' },
  { value: '10K+', label: 'Contracts Analyzed' },
];

export default function HomePage() {
  return (
    <div className="flex flex-col min-h-screen">
      {/* Navigation */}
      <header className="border-b bg-background/95 backdrop-blur supports-[backdrop-filter]:bg-background/60 sticky top-0 z-50">
        <div className="container mx-auto flex h-16 items-center justify-between px-4">
          <div className="flex items-center gap-8">
            <Link href="/" className="flex items-center gap-2 font-bold text-xl">
              <Shield className="h-6 w-6 text-primary" />
              <span>ContractLens</span>
            </Link>
            <nav className="hidden md:flex items-center gap-6">
              <Link href="/pricing" className="text-sm font-medium text-muted-foreground hover:text-foreground transition-colors">Pricing</Link>
              <Link href="#features" className="text-sm font-medium text-muted-foreground hover:text-foreground transition-colors">Features</Link>
              <Link href="#how-it-works" className="text-sm font-medium text-muted-foreground hover:text-foreground transition-colors">How It Works</Link>
            </nav>
          </div>
          <div className="flex items-center gap-4">
            <Link href="/login" className="text-sm font-medium text-muted-foreground hover:text-foreground transition-colors">Sign In</Link>
            <Link href="/register">
              <Button size="sm">Get Started Free</Button>
            </Link>
          </div>
        </div>
      </header>

      {/* Hero Section */}
      <main className="flex-1">
        <section className="relative py-20 md:py-32 overflow-hidden">
          <div className="container mx-auto px-4">
            <div className="mx-auto max-w-4xl text-center">
              <Badge variant="secondary" className="mb-6 animate-fade-in">
                <Zap className="mr-1 h-3 w-3" />
                Now powered by GPT-4o • 94% attorney-level accuracy
              </Badge>
              <h1 className="mb-6 text-4xl font-bold tracking-tight sm:text-5xl md:text-6xl animate-slide-up">
                Stop Signing Contracts{' '}
                <span className="text-primary">You Don&apos;t Understand</span>
              </h1>
              <p className="mb-8 text-lg text-muted-foreground max-w-2xl mx-auto animate-slide-up" style={{ animationDelay: '100ms' }}>
                Upload any contract and get instant AI-powered risk analysis, plain English summaries, 
                and negotiation tips. Protect your business without expensive legal fees.
              </p>
              <div className="flex flex-col sm:flex-row items-center justify-center gap-4 animate-slide-up" style={{ animationDelay: '200ms' }}>
                <Link href="/register">
                  <Button size="lg" className="gap-2 w-full sm:w-auto">
                    <Upload className="h-4 w-4" />
                    Analyze Your First Contract Free
                  </Button>
                </Link>
                <Link href="/pricing">
                  <Button variant="outline" size="lg" className="w-full sm:w-auto">
                    View Pricing
                    <ArrowRight className="h-4 w-4 ml-2" />
                  </Button>
                </Link>
              </div>
              <div className="mt-10 flex flex-wrap items-center justify-center gap-8 text-sm text-muted-foreground animate-fade-in" style={{ animationDelay: '300ms' }}>
                <div className="flex items-center gap-2">
                  <CheckCircle className="h-4 w-4 text-success" />
                  <span>No credit card required</span>
                </div>
                <div className="flex items-center gap-2">
                  <CheckCircle className="h-4 w-4 text-success" />
                  <span>3 free reviews/month</span>
                </div>
                <div className="flex items-center gap-2">
                  <CheckCircle className="h-4 w-4 text-success" />
                  <span>Cancel anytime</span>
                </div>
              </div>
            </div>

            {/* Stats */}
            <div className="mt-16 grid grid-cols-2 md:grid-cols-4 gap-6 md:gap-8">
              {stats.map((stat, i) => (
                <div key={stat.label} className="text-center animate-slide-up" style={{ animationDelay: `${400 + i * 100}ms` }}>
                  <div className="text-3xl md:text-4xl font-bold text-foreground">{stat.value}</div>
                  <div className="mt-1 text-sm text-muted-foreground">{stat.label}</div>
                </div>
              ))}
            </div>
          </div>
        </section>

        {/* Features */}
        <section id="features" className="py-20 bg-muted/30">
          <div className="container mx-auto px-4">
            <div className="mx-auto max-w-2xl text-center mb-16">
              <h2 className="text-3xl font-bold tracking-tight sm:text-4xl">Why ContractLens?</h2>
              <p className="mt-4 text-lg text-muted-foreground">
                Built for small businesses and freelancers who can&apos;t afford $300+/hour legal reviews 
                but still need to protect their interests.
              </p>
            </div>
            <div className="grid md:grid-cols-2 lg:grid-cols-3 gap-6">
              {features.map((feature, i) => (
                <Card key={feature.title} className="animate-slide-up" style={{ animationDelay: `${i * 100}ms` }}>
                  <CardHeader>
                    <div className="mb-3 inline-flex h-12 w-12 items-center justify-center rounded-lg bg-primary/10 text-primary">
                      <feature.icon className="h-6 w-6" />
                    </div>
                    <CardTitle>{feature.title}</CardTitle>
                  </CardHeader>
                  <CardContent>
                    <p className="text-muted-foreground">{feature.description}</p>
                  </CardContent>
                </Card>
              ))}
            </div>
          </div>
        </section>

        {/* How It Works */}
        <section id="how-it-works" className="py-20">
          <div className="container mx-auto px-4">
            <div className="mx-auto max-w-2xl text-center mb-16">
              <h2 className="text-3xl font-bold tracking-tight sm:text-4xl">How It Works</h2>
              <p className="mt-4 text-lg text-muted-foreground">
                From upload to actionable insights in three simple steps.
              </p>
            </div>
            <div className="grid md:grid-cols-3 gap-8">
              {[
                {
                  step: '01',
                  title: 'Upload Your Contract',
                  description: 'Drag and drop PDF, DOCX, or text files. We support contracts up to 10MB.',
                  icon: Upload,
                },
                {
                  step: '02',
                  title: 'AI Analysis',
                  description: 'Our GPT-4o powered engine reviews every clause, identifies risks, and generates recommendations.',
                  icon: Brain,
                },
                {
                  step: '03',
                  title: 'Get Actionable Results',
                  description: 'Receive risk score, plain English summary, key findings, and specific negotiation tips.',
                  icon: FileText,
                },
              ].map((step, i) => (
                <Card key={step.title} className="relative animate-slide-up" style={{ animationDelay: `${i * 150}ms` }}>
                  <div className="mb-4 text-4xl font-bold text-muted-foreground/20">{step.step}</div>
                  <div className="mb-4 inline-flex h-12 w-12 items-center justify-center rounded-lg bg-primary/10 text-primary">
                    <step.icon className="h-6 w-6" />
                  </div>
                  <CardHeader>
                    <CardTitle>{step.title}</CardTitle>
                  </CardHeader>
                  <CardContent>
                    <p className="text-muted-foreground">{step.description}</p>
                  </CardContent>
                </Card>
              ))}
            </div>
          </div>
        </section>

        {/* Supported Contract Types */}
        <section className="py-20 bg-muted/30">
          <div className="container mx-auto px-4">
            <div className="mx-auto max-w-2xl text-center mb-12">
              <h2 className="text-3xl font-bold tracking-tight sm:text-4xl">Supported Contract Types</h2>
              <p className="mt-4 text-lg text-muted-foreground">
                We analyze the contracts small businesses and freelancers encounter every day.
              </p>
            </div>
            <div className="grid grid-cols-2 md:grid-cols-3 lg:grid-cols-5 gap-4">
              {supportedContracts.map((type) => (
                <Badge key={type} variant="outline" className="h-auto px-4 py-3 text-base font-normal text-left justify-start gap-2">
                  <FileText className="h-4 w-4" />
                  {type}
                </Badge>
              ))}
            </div>
          </div>
        </section>

        {/* CTA */}
        <section className="py-20">
          <div className="container mx-auto px-4">
            <Card className="bg-primary text-primary-foreground">
              <CardContent className="py-16 px-6 md:py-24 md:px-12 text-center">
                <h2 className="text-3xl font-bold tracking-tight sm:text-4xl">
                  Ready to Review Your First Contract?
                </h2>
                <p className="mt-4 text-lg opacity-90 max-w-2xl mx-auto">
                  Join thousands of small businesses and freelancers who trust ContractLens to protect their interests.
                  Start with 3 free reviews per month.
                </p>
                <div className="mt-8 flex flex-col sm:flex-row items-center justify-center gap-4">
                  <Link href="/register">
                    <Button size="lg" variant="secondary" className="gap-2 w-full sm:w-auto">
                      <Upload className="h-4 w-4" />
                      Start Free Analysis
                    </Button>
                  </Link>
                  <Link href="/pricing">
                    <Button size="lg" variant="outline" className="border-primary-foreground/20 text-primary-foreground hover:bg-primary-foreground/10 w-full sm:w-auto">
                      See Plans
                    </Button>
                  </Link>
                </div>
              </CardContent>
            </Card>
          </div>
        </section>

        {/* Trust Indicators */}
        <section className="py-12 border-t">
          <div className="container mx-auto px-4">
            <div className="grid grid-cols-3 md:grid-cols-6 gap-8 text-center">
              {[
                { icon: Lock, title: 'Bank-Grade Security', desc: 'SOC 2 compliant, encrypted at rest and in transit' },
                { icon: Users, title: 'Trusted by 10K+', desc: 'Small businesses, freelancers, and agencies worldwide' },
                { icon: Scale, title: 'Attorney-Validated', desc: 'Analysis reviewed by practicing contract attorneys' },
                { icon: Brain, title: 'GPT-4o Powered', desc: 'Latest AI model for highest accuracy analysis' },
                { icon: DollarSign, title: 'Transparent Pricing', desc: 'No hidden fees, cancel anytime, no contracts' },
                { icon: Clock, title: '24/7 Availability', desc: 'Get results in minutes, not business days' },
              ].map((item) => (
                <div key={item.title} className="p-4">
                  <div className="mx-auto mb-3 inline-flex h-12 w-12 items-center justify-center rounded-lg bg-muted text-muted-foreground">
                    <item.icon className="h-6 w-6" />
                  </div>
                  <h3 className="font-semibold">{item.title}</h3>
                  <p className="mt-1 text-sm text-muted-foreground">{item.desc}</p>
                </div>
              ))}
            </div>
          </div>
        </section>
      </main>

      {/* Footer */}
      <footer className="border-t bg-muted/30 py-12">
        <div className="container mx-auto px-4">
          <div className="grid md:grid-cols-4 gap-8">
            <div>
              <Link href="/" className="flex items-center gap-2 font-bold text-xl">
                <Shield className="h-6 w-6 text-primary" />
                <span>ContractLens</span>
              </Link>
              <p className="mt-4 text-sm text-muted-foreground max-w-xs">
                AI-powered contract review for small businesses and freelancers. 
                Understand what you&apos;re signing before you sign.
              </p>
            </div>
            <div>
              <h4 className="font-semibold">Product</h4>
              <ul className="mt-4 space-y-2 text-sm text-muted-foreground">
                <li><Link href="/pricing" className="hover:text-foreground transition-colors">Pricing</Link></li>
                <li><Link href="#features" className="hover:text-foreground transition-colors">Features</Link></li>
                <li><Link href="#how-it-works" className="hover:text-foreground transition-colors">How It Works</Link></li>
                <li><Link href="/login" className="hover:text-foreground transition-colors">Login</Link></li>
              </ul>
            </div>
            <div>
              <h4 className="font-semibold">Company</h4>
              <ul className="mt-4 space-y-2 text-sm text-muted-foreground">
                <li><Link href="/about" className="hover:text-foreground transition-colors">About</Link></li>
                <li><Link href="/blog" className="hover:text-foreground transition-colors">Blog</Link></li>
                <li><Link href="/careers" className="hover:text-foreground transition-colors">Careers</Link></li>
                <li><Link href="/contact" className="hover:text-foreground transition-colors">Contact</Link></li>
              </ul>
            </div>
            <div>
              <h4 className="font-semibold">Legal</h4>
              <ul className="mt-4 space-y-2 text-sm text-muted-foreground">
                <li><Link href="/privacy" className="hover:text-foreground transition-colors">Privacy Policy</Link></li>
                <li><Link href="/terms" className="hover:text-foreground transition-colors">Terms of Service</Link></li>
                <li><Link href="/security" className="hover:text-foreground transition-colors">Security</Link></li>
                <li><Link href="/cookies" className="hover:text-foreground transition-colors">Cookie Policy</Link></li>
              </ul>
            </div>
          </div>
          <div className="mt-12 pt-8 border-t text-center text-sm text-muted-foreground">
            <p>© {new Date().getFullYear()} ContractLens. All rights reserved.</p>
            <p className="mt-1">Not legal advice. Consult an attorney for legal decisions.</p>
          </div>
        </div>
      </footer>
    </div>
  );
}