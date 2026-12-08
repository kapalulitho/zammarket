'use client';

import { useState, useEffect, useCallback } from 'react';
import { useSession } from 'next-auth/react';
import { useRouter } from 'next/navigation';
import { Tabs, TabsContent, TabsList, TabsTrigger } from '@/components/ui/tabs';
import { Card, CardContent, CardHeader, CardTitle, CardDescription } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { Badge } from '@/components/ui/badge';
import { Avatar, AvatarFallback, AvatarImage } from '@/components/ui/avatar';
import { Separator } from '@/components/ui/separator';
import { Progress } from '@/components/ui/progress';
import { 
  User, Lock, Shield, DollarSign, CreditCard, 
  CheckCircle, XCircle, ArrowRight, Bell,
  Download, Trash2, AlertTriangle
} from 'lucide-react';
import { cn } from '@/lib/utils';
import { toast } from 'sonner';

interface UsageData {
  current: {
    reviewsCount: number;
    pagesProcessed: number;
  };
  previous: {
    reviewsCount: number;
    pagesProcessed: number;
  };
  limits: {
    reviews: number;
    pages: number;
  };
  plan: string;
}

const PLAN_LIMITS = {
  FREE: { reviews: 3, pages: 10, price: 0, name: 'Free' },
  PRO: { reviews: 50, pages: 100, price: 49, name: 'Pro' },
  ENTERPRISE: { reviews: 500, pages: 1000, price: 199, name: 'Enterprise' },
};

export default function SettingsPage() {
  const { data: session, update } = useSession();
  const router = useRouter();
  const [activeTab, setActiveTab] = useState('profile');
  const [name, setName] = useState(session?.user?.name || '');
  const [email] = useState(session?.user?.email || '');
  const [currentPassword, setCurrentPassword] = useState('');
  const [newPassword, setNewPassword] = useState('');
  const [confirmPassword, setConfirmPassword] = useState('');
  const [isSaving, setIsSaving] = useState(false);
  const [isChangingPassword, setIsChangingPassword] = useState(false);
  const [usage, setUsage] = useState<UsageData | null>(null);

  const fetchUsage = useCallback(async () => {
    try {
      const response = await fetch('/api/usage');
      if (response.ok) {
        const data = await response.json();
        setUsage(data);
      }
    } catch {
      // Ignore
    }
  }, []);

  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect
    fetchUsage();
  }, [fetchUsage]);

  const handleSaveProfile = async () => {
    if (!name.trim()) {
      toast.error('Name is required');
      return;
    }
    setIsSaving(true);
    try {
      const response = await fetch('/api/user/profile', {
        method: 'PATCH',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ name }),
      });
      if (response.ok) {
        await update({ name });
        toast.success('Profile updated');
      } else {
        toast.error('Failed to update profile');
      }
    } catch {
      toast.error('Failed to update profile');
    } finally {
      setIsSaving(false);
    }
  };

  const handleChangePassword = async () => {
    if (newPassword.length < 8) {
      toast.error('Password must be at least 8 characters');
      return;
    }
    if (newPassword !== confirmPassword) {
      toast.error('Passwords do not match');
      return;
    }
    setIsChangingPassword(true);
    try {
      const response = await fetch('/api/user/password', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ currentPassword, newPassword }),
      });
      if (response.ok) {
        toast.success('Password changed');
        setCurrentPassword('');
        setNewPassword('');
        setConfirmPassword('');
      } else {
        const error = await response.json();
        toast.error(error.error || 'Failed to change password');
      }
    } catch {
      toast.error('Failed to change password');
    } finally {
      setIsChangingPassword(false);
    }
  };

  const handleSubscribe = async (priceId: string) => {
    try {
      const response = await fetch('/api/stripe/checkout', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ priceId }),
      });
      const data = await response.json();
      if (data.url) {
        window.location.href = data.url;
      } else {
        toast.error('Failed to create checkout session');
      }
    } catch {
      toast.error('Failed to start checkout');
    }
  };

  const handleManageBilling = async () => {
    try {
      const response = await fetch('/api/stripe/portal', {
        method: 'POST',
      });
      const data = await response.json();
      if (data.url) {
        window.location.href = data.url;
      } else {
        toast.error('No active subscription to manage');
      }
    } catch {
      toast.error('Failed to open billing portal');
    }
  };

  const handleDeleteAccount = async () => {
    if (!confirm('Are you sure you want to delete your account? This action cannot be undone.')) return;
    if (!confirm('This will permanently delete all your contracts and analyses. Are you absolutely sure?')) return;

    try {
      const response = await fetch('/api/user/account', { method: 'DELETE' });
      if (response.ok) {
        toast.success('Account deleted');
        router.push('/');
        router.refresh();
      } else {
        toast.error('Failed to delete account');
      }
    } catch {
      toast.error('Failed to delete account');
    }
  };

  const currentPlan = session?.user?.role || 'FREE';
  const planInfo = PLAN_LIMITS[currentPlan as keyof typeof PLAN_LIMITS];
  const currentUsage = usage?.current || { reviewsCount: 0, pagesProcessed: 0 };

  return (
    <div className="container mx-auto px-4 py-8 max-w-4xl">
      <div className="flex items-center gap-4 mb-8">
        <Button variant="ghost" size="icon" onClick={() => router.back()}>
          <ArrowRight className="h-4 w-4 rotate-180" />
        </Button>
        <div>
          <h1 className="text-3xl font-bold">Settings</h1>
          <p className="text-muted-foreground">Manage your account, subscription, and preferences</p>
        </div>
      </div>

      <Tabs value={activeTab} onValueChange={setActiveTab} className="w-full">
        <TabsList className="grid w-full grid-cols-4">
          <TabsTrigger value="profile">Profile</TabsTrigger>
          <TabsTrigger value="billing">Billing</TabsTrigger>
          <TabsTrigger value="security">Security</TabsTrigger>
          <TabsTrigger value="danger">Danger Zone</TabsTrigger>
        </TabsList>

        {/* Profile Tab */}
        <TabsContent value="profile" className="space-y-6">
          <Card>
            <CardHeader>
              <CardTitle className="flex items-center gap-2">
                <User className="h-5 w-5" />
                Profile Information
              </CardTitle>
              <CardDescription>Update your personal information</CardDescription>
            </CardHeader>
            <CardContent className="space-y-4">
              <div className="flex items-center gap-6">
                <Avatar className="h-20 w-20">
                  <AvatarImage src={session?.user?.image || ''} alt={session?.user?.name || ''} />
                  <AvatarFallback className="text-2xl">
                    {session?.user?.name?.[0] || session?.user?.email?.[0]?.toUpperCase()}
                  </AvatarFallback>
                </Avatar>
                <div>
                  <p className="text-lg font-semibold">{session?.user?.name || 'Unnamed User'}</p>
                  <p className="text-muted-foreground">{session?.user?.email}</p>
                  <Badge variant="outline" className="mt-2">{currentPlan} Plan</Badge>
                </div>
              </div>
              <Separator />
              <div className="grid gap-4 md:grid-cols-2">
                <div className="space-y-2">
                  <Label htmlFor="name">Full Name</Label>
                  <Input
                    id="name"
                    value={name}
                    onChange={(e) => setName(e.target.value)}
                    placeholder="John Doe"
                  />
                </div>
                <div className="space-y-2">
                  <Label htmlFor="email">Email</Label>
                  <Input
                    id="email"
                    type="email"
                    value={email}
                    disabled
                    className="bg-muted"
                  />
                  <p className="text-xs text-muted-foreground">Email cannot be changed. Contact support if needed.</p>
                </div>
              </div>
              <Button onClick={handleSaveProfile} disabled={isSaving}>
                {isSaving ? 'Saving...' : 'Save Changes'}
              </Button>
            </CardContent>
          </Card>

          {/* Usage Stats */}
          <Card>
            <CardHeader>
              <CardTitle className="flex items-center gap-2">
                <Download className="h-5 w-5" />
                Monthly Usage
              </CardTitle>
              <CardDescription>Track your contract review usage for the current billing period</CardDescription>
            </CardHeader>
            <CardContent>
              <div className="grid gap-4 md:grid-cols-2">
                <div className="space-y-2">
                  <div className="flex justify-between text-sm">
                    <span className="text-muted-foreground">Contract Reviews</span>
                    <span className="font-medium">{currentUsage.reviewsCount} / {planInfo.reviews}</span>
                  </div>
                  <Progress value={Math.min(100, (currentUsage.reviewsCount / planInfo.reviews) * 100)} />
                </div>
                <div className="space-y-2">
                  <div className="flex justify-between text-sm">
                    <span className="text-muted-foreground">Pages Processed</span>
                    <span className="font-medium">{currentUsage.pagesProcessed} / {planInfo.pages}</span>
                  </div>
                  <Progress value={Math.min(100, (currentUsage.pagesProcessed / planInfo.pages) * 100)} />
                </div>
              </div>
              <p className="text-xs text-muted-foreground mt-4">
                Resets on the 1st of each month. Upgrade your plan for higher limits.
              </p>
            </CardContent>
          </Card>
        </TabsContent>

        {/* Billing Tab */}
        <TabsContent value="billing" className="space-y-6">
          <Card>
            <CardHeader>
              <CardTitle className="flex items-center gap-2">
                <DollarSign className="h-5 w-5" />
                Current Plan
              </CardTitle>
              <CardDescription>Your current subscription and billing details</CardDescription>
            </CardHeader>
            <CardContent className="space-y-4">
              <div className="p-4 bg-muted/50 rounded-lg">
                <div className="flex items-center justify-between">
                  <div className="flex items-center gap-4">
                    <div className="p-3 bg-primary/10 rounded-lg">
                      <Shield className="h-6 w-6 text-primary" />
                    </div>
                    <div>
                      <p className="text-xl font-bold">{planInfo.name}</p>
                      <p className="text-muted-foreground">
                        {planInfo.price === 0 ? 'Free forever' : `$${planInfo.price}/month`}
                      </p>
                    </div>
                  </div>
                  <Badge variant={currentPlan === 'FREE' ? 'outline' : 'default'}>
                    {currentPlan}
                  </Badge>
                </div>
                <div className="mt-4 grid gap-4 md:grid-cols-3 text-sm">
                  <div className="p-3 bg-background rounded">
                    <p className="text-muted-foreground">Reviews/Month</p>
                    <p className="font-semibold">{planInfo.reviews}</p>
                  </div>
                  <div className="p-3 bg-background rounded">
                    <p className="text-muted-foreground">Max Pages/Contract</p>
                    <p className="font-semibold">{planInfo.pages}</p>
                  </div>
                  <div className="p-3 bg-background rounded">
                    <p className="text-muted-foreground">Priority Support</p>
                    <p className="font-semibold">{currentPlan === 'FREE' ? 'No' : currentPlan === 'PRO' ? 'Email' : 'Dedicated'}</p>
                  </div>
                </div>
              </div>

              {currentPlan !== 'ENTERPRISE' && (
                <div className="space-y-4">
                  <p className="font-medium">Upgrade your plan</p>
                  <div className="grid gap-4 md:grid-cols-2">
                    {Object.entries(PLAN_LIMITS)
                      .filter(([key]) => key !== currentPlan && (currentPlan === 'FREE' || key === 'PRO' || key === 'ENTERPRISE'))
                      .map(([key, plan]) => (
                        <Card key={key} className={cn('relative', key === 'PRO' && 'border-primary ring-2 ring-primary')}>
                          {key === 'PRO' && (
                            <div className="absolute -top-2 right-2">
                              <Badge variant="default" className="px-2 py-0.5 text-xs">Recommended</Badge>
                            </div>
                          )}
                          <CardContent className="pt-6">
                            <div className="text-center mb-4">
                              <p className="text-3xl font-bold">${plan.price}</p>
                              <p className="text-muted-foreground">/month</p>
                            </div>
                            <h3 className="font-semibold text-center mb-4">{plan.name}</h3>
                            <ul className="space-y-2 mb-6 text-sm">
                              <li className="flex items-center gap-2 text-success"><CheckCircle className="h-4 w-4" />{plan.reviews} reviews/month</li>
                              <li className="flex items-center gap-2 text-success"><CheckCircle className="h-4 w-4" />{plan.pages} pages/contract</li>
                              <li className="flex items-center gap-2 text-success"><CheckCircle className="h-4 w-4" />Export reports</li>
                              <li className="flex items-center gap-2 text-success"><CheckCircle className="h-4 w-4" />Priority processing</li>
                              {key !== 'FREE' && (
                                <>
                                  <li className="flex items-center gap-2 text-success"><CheckCircle className="h-4 w-4" />Team collaboration</li>
                                  <li className="flex items-center gap-2 text-success"><CheckCircle className="h-4 w-4" />Custom clause library</li>
                                </>
                              )}
                              {key === 'ENTERPRISE' && (
                                <>
                                  <li className="flex items-center gap-2 text-success"><CheckCircle className="h-4 w-4" />API access</li>
                                  <li className="flex items-center gap-2 text-success"><CheckCircle className="h-4 w-4" />Dedicated support + SLA</li>
                                  <li className="flex items-center gap-2 text-success"><CheckCircle className="h-4 w-4" />Custom integrations</li>
                                </>
                              )}
                            </ul>
                            <Button 
                              className="w-full" 
                              variant={key === 'PRO' ? 'default' : 'outline'}
                              onClick={() => handleSubscribe(key === 'PRO' ? 'price_pro_monthly' : 'price_enterprise_monthly')}
                            >
                              {currentPlan === 'FREE' ? 'Upgrade' : 'Switch Plan'}
                            </Button>
                          </CardContent>
                        </Card>
                      ))}
                  </div>
                </div>
              )}

              {currentPlan !== 'FREE' && (
                <Button variant="outline" className="w-full mt-4" onClick={handleManageBilling}>
                  <CreditCard className="h-4 w-4 mr-2" />
                  Manage Subscription
                </Button>
              )}
            </CardContent>
          </Card>

          {/* Billing History */}
          <Card>
            <CardHeader>
              <CardTitle>Billing History</CardTitle>
            </CardHeader>
            <CardContent>
              <p className="text-muted-foreground text-center py-8">
                Billing history will appear here after your first payment.
                <br />
                Invoices are available in the Stripe billing portal.
              </p>
            </CardContent>
          </Card>
        </TabsContent>

        {/* Security Tab */}
        <TabsContent value="security" className="space-y-6">
          <Card>
            <CardHeader>
              <CardTitle className="flex items-center gap-2">
                <Lock className="h-5 w-5" />
                Change Password
              </CardTitle>
              <CardDescription>Update your password to keep your account secure</CardDescription>
            </CardHeader>
            <CardContent className="space-y-4">
              <div className="grid gap-4 md:grid-cols-3">
                <div className="space-y-2">
                  <Label htmlFor="currentPassword">Current Password</Label>
                  <Input
                    id="currentPassword"
                    type="password"
                    value={currentPassword}
                    onChange={(e) => setCurrentPassword(e.target.value)}
                    placeholder="••••••••"
                  />
                </div>
                <div className="space-y-2">
                  <Label htmlFor="newPassword">New Password</Label>
                  <Input
                    id="newPassword"
                    type="password"
                    value={newPassword}
                    onChange={(e) => setNewPassword(e.target.value)}
                    placeholder="••••••••"
                  />
                </div>
                <div className="space-y-2">
                  <Label htmlFor="confirmPassword">Confirm New Password</Label>
                  <Input
                    id="confirmPassword"
                    type="password"
                    value={confirmPassword}
                    onChange={(e) => setConfirmPassword(e.target.value)}
                    placeholder="••••••••"
                  />
                </div>
              </div>
              <Button onClick={handleChangePassword} disabled={isChangingPassword}>
                {isChangingPassword ? 'Changing...' : 'Change Password'}
              </Button>
            </CardContent>
          </Card>

          <Card>
            <CardHeader>
              <CardTitle className="flex items-center gap-2">
                <Shield className="h-5 w-5" />
                Security Features
              </CardTitle>
            </CardHeader>
            <CardContent className="space-y-4">
              <div className="flex items-center justify-between p-3 bg-muted/50 rounded">
                <div className="flex items-center gap-3">
                  <CheckCircle className="h-5 w-5 text-success" />
                  <span>Secure password hashing (bcrypt)</span>
                </div>
              </div>
              <div className="flex items-center justify-between p-3 bg-muted/50 rounded">
                <div className="flex items-center gap-3">
                  <CheckCircle className="h-5 w-5 text-success" />
                  <span>HTTPS-only cookies</span>
                </div>
              </div>
              <div className="flex items-center justify-between p-3 bg-muted/50 rounded">
                <div className="flex items-center gap-3">
                  <CheckCircle className="h-5 w-5 text-success" />
                  <span>CSRF protection</span>
                </div>
              </div>
              <div className="flex items-center justify-between p-3 bg-muted/50 rounded">
                <div className="flex items-center gap-3">
                  <CheckCircle className="h-5 w-5 text-success" />
                  <span>Rate limiting on API endpoints</span>
                </div>
              </div>
              <div className="flex items-center justify-between p-3 bg-muted/50 rounded">
                <div className="flex items-center gap-3">
                  <XCircle className="h-5 w-5 text-muted-foreground" />
                  <span>Two-factor authentication (coming soon)</span>
                </div>
              </div>
            </CardContent>
          </Card>

          <Card>
            <CardHeader>
              <CardTitle className="flex items-center gap-2">
                <Bell className="h-5 w-5" />
                Notifications
              </CardTitle>
            </CardHeader>
            <CardContent className="space-y-4">
              <label className="flex items-center justify-between cursor-pointer">
                <div>
                  <p className="font-medium">Email notifications</p>
                  <p className="text-sm text-muted-foreground">Receive analysis completion emails</p>
                </div>
                <input type="checkbox" defaultChecked className="w-4 h-4 rounded border-gray-300 text-primary focus:ring-primary" />
              </label>
              <label className="flex items-center justify-between cursor-pointer">
                <div>
                  <p className="font-medium">Weekly usage summary</p>
                  <p className="text-sm text-muted-foreground">Get a weekly digest of your contract reviews</p>
                </div>
                <input type="checkbox" className="w-4 h-4 rounded border-gray-300 text-primary focus:ring-primary" />
              </label>
              <label className="flex items-center justify-between cursor-pointer">
                <div>
                  <p className="font-medium">Security alerts</p>
                  <p className="text-sm text-muted-foreground">Notify me of suspicious account activity</p>
                </div>
                <input type="checkbox" defaultChecked className="w-4 h-4 rounded border-gray-300 text-primary focus:ring-primary" />
              </label>
            </CardContent>
          </Card>
        </TabsContent>

        {/* Danger Zone Tab */}
        <TabsContent value="danger" className="space-y-6">
          <Card className="border-destructive/20">
            <CardHeader>
              <CardTitle className="flex items-center gap-2 text-destructive">
                <AlertTriangle className="h-5 w-5" />
                Danger Zone
              </CardTitle>
              <CardDescription>
                These actions are irreversible. Please be certain before proceeding.
              </CardDescription>
            </CardHeader>
            <CardContent className="space-y-6">
              <div className="p-4 border border-destructive/20 rounded-lg">
                <div className="flex items-center justify-between">
                  <div>
                    <p className="font-medium">Delete All Contracts</p>
                    <p className="text-sm text-muted-foreground">Permanently remove all your contracts and analyses</p>
                  </div>
                  <Button variant="destructive" onClick={() => toast.error('Not implemented yet')}>
                    <Trash2 className="h-4 w-4 mr-2" />
                    Delete All
                  </Button>
                </div>
              </div>

              <Separator />

              <div className="p-4 border-2 border-destructive/30 rounded-lg bg-destructive/5">
                <div className="flex items-center justify-between">
                  <div>
                    <p className="font-medium text-destructive">Delete Account</p>
                    <p className="text-sm text-muted-foreground">
                      Permanently delete your account and all associated data. 
                      This cannot be undone.
                    </p>
                  </div>
                  <Button variant="destructive" onClick={handleDeleteAccount}>
                    <Trash2 className="h-4 w-4 mr-2" />
                    Delete Account
                  </Button>
                </div>
              </div>
            </CardContent>
          </Card>
        </TabsContent>
      </Tabs>
    </div>
  );
}