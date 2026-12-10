'use client';

import { useState } from 'react';
import { useSession } from 'next-auth/react';
import { useRouter } from 'next/navigation';
import Link from 'next/link';
import { Button } from '@/components/ui/button';
import { Card, CardContent } from '@/components/ui/card';
import { Badge } from '@/components/ui/badge';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuTrigger, DropdownMenuSeparator } from '@/components/ui/dropdown-menu';
import { Progress } from '@/components/ui/progress';
import { Avatar, AvatarFallback, AvatarImage } from '@/components/ui/avatar';
import { Dialog, DialogContent, DialogHeader, DialogTitle, DialogTrigger, DialogFooter } from '@/components/ui/dialog';
import { 
  Upload, FileText, Search, MoreVertical, Trash2, Eye, Download, 
  Shield, Brain, DollarSign, Users, Settings, LogOut,
  ChevronDown, Plus, X, TriangleAlert
} from 'lucide-react';
import { formatDate, formatBytes, getRiskColor, getScoreColor, getStatusColor, cn } from '@/lib/utils';
import { toast } from 'sonner';

interface Contract {
  id: string;
  title: string;
  originalName: string;
  fileType: string;
  fileSize: number;
  filePath: string;
  content: string;
  status: string;
  createdAt: string;
  updatedAt: string;
  reviews: Review[];
}

interface Review {
  id: string;
  contractId: string;
  userId: string;
  overallScore: number;
  riskLevel: string;
  summary: string;
  keyFindings: string;
  clauses: string;
  recommendations: string;
  plainEnglish: string;
  negotiationTips: string;
  isMock: boolean;
  createdAt: string;
  updatedAt: string;
}

interface Clause {
  title: string;
  originalText: string;
  riskLevel: string;
  explanation: string;
  suggestion: string;
}

const riskLabels = {
  CRITICAL: 'Critical',
  HIGH: 'High Risk',
  MEDIUM: 'Medium Risk',
  LOW: 'Low Risk',
};

export default function DashboardPage() {
  const { data: session } = useSession();
  const router = useRouter();
  const [contracts, setContracts] = useState<Contract[]>([]);
  const [isLoading, setIsLoading] = useState(true);
  const [searchQuery, setSearchQuery] = useState('');
  const [statusFilter, setStatusFilter] = useState('');
  const [isUploading, setIsUploading] = useState(false);
  const [uploadProgress, setUploadProgress] = useState(0);
  const [showUploadDialog, setShowUploadDialog] = useState(false);
  const [selectedFile, setSelectedFile] = useState<File | null>(null);
  const [contractTitle, setContractTitle] = useState('');

  const fetchContracts = async () => {
    try {
      const params = new URLSearchParams();
      if (searchQuery) params.set('search', searchQuery);
      if (statusFilter) params.set('status', statusFilter);
      
      const response = await fetch(`/api/contracts?${params}`);
      if (response.ok) {
        const data = await response.json();
        setContracts(data.contracts);
      }
    } catch {
      toast.error('Failed to load contracts');
    } finally {
      setIsLoading(false);
    }
  };

  const handleFileSelect = (file: File) => {
      setSelectedFile(file);
      setContractTitle(file.name.replace(/\.[^/.]+$/, ''));
    };

  const handleUpload = async () => {
    if (!selectedFile) return;

    setIsUploading(true);
    setUploadProgress(0);

    try {
      const formData = new FormData();
      formData.append('file', selectedFile);
      formData.append('title', contractTitle);

      const response = await fetch('/api/contracts', {
        method: 'POST',
        body: formData,
      });

      setUploadProgress(50);

      if (!response.ok) {
        const error = await response.json();
        throw new Error(error.error || 'Upload failed');
      }

      setUploadProgress(100);
      const data = await response.json();
      
      toast.success('Contract analyzed successfully!');
      setShowUploadDialog(false);
      setSelectedFile(null);
      setContractTitle('');
      fetchContracts();
      
      // Navigate to review page
      router.push(`/contracts/${data.contract.id}`);
      router.refresh();
    } catch (error: unknown) {
      toast.error(error instanceof Error ? error.message : 'Upload failed');
    } finally {
      setIsUploading(false);
      setUploadProgress(0);
    }
  };

  const handleDelete = async (id: string) => {
    if (!confirm('Are you sure you want to delete this contract and its analysis?')) return;

    try {
      const response = await fetch(`/api/contracts/${id}`, { method: 'DELETE' });
      if (response.ok) {
        toast.success('Contract deleted');
        fetchContracts();
      } else {
        toast.error('Failed to delete contract');
      }
    } catch {
      toast.error('Failed to delete contract');
    }
  };

  const filteredContracts = contracts.filter((contract) => {
    const matchesSearch = contract.title.toLowerCase().includes(searchQuery.toLowerCase()) ||
      contract.originalName.toLowerCase().includes(searchQuery.toLowerCase());
    const matchesStatus = !statusFilter || contract.status === statusFilter;
    return matchesSearch && matchesStatus;
  });

  if (isLoading) {
    return (
      <div className="flex min-h-screen">
        <aside className="w-64 border-r bg-card p-4 hidden md:block">
          <Sidebar />
        </aside>
        <main className="flex-1 p-8">
          <div className="animate-pulse space-y-8 max-w-4xl mx-auto">
            <div className="h-8 bg-muted rounded w-1/3"></div>
            <div className="grid gap-6 md:grid-cols-3">
              {[1, 2, 3].map((i) => (
                <div key={i} className="h-48 bg-card border rounded-lg p-6"></div>
              ))}
            </div>
          </div>
        </main>
      </div>
    );
  }

  return (
    <div className="flex min-h-screen bg-background">
      {/* Sidebar */}
      <aside className="w-64 border-r bg-card hidden md:block flex flex-col">
        <div className="p-4 border-b">
          <Link href="/dashboard" className="flex items-center gap-2 font-bold text-xl">
            <Shield className="h-6 w-6 text-primary" />
            <span>ContractLens</span>
          </Link>
        </div>
        <nav className="flex-1 p-4 space-y-1">
          <Link href="/dashboard" className="flex items-center gap-3 px-3 py-2 rounded-lg bg-primary text-primary-foreground">
            <FileText className="h-5 w-5" />
            <span>My Contracts</span>
          </Link>
          <Link href="/settings" className="flex items-center gap-3 px-3 py-2 rounded-lg text-muted-foreground hover:bg-accent hover:text-foreground transition-colors">
            <Settings className="h-5 w-5" />
            <span>Settings</span>
          </Link>
          {session!.user.role === 'PRO' || session!.user.role === 'ENTERPRISE' ? (
            <Link href="/team" className="flex items-center gap-3 px-3 py-2 rounded-lg text-muted-foreground hover:bg-accent hover:text-foreground transition-colors">
              <Users className="h-5 w-5" />
              <span>Team</span>
            </Link>
          ) : null}
        </nav>
        <div className="p-4 border-t">
          <div className="flex items-center gap-3 px-3 py-2">
            <Avatar className="h-8 w-8">
              <AvatarImage src={session?.user?.image || ''} alt={session?.user?.name || ''} />
              <AvatarFallback>{session?.user?.name?.[0] || session?.user?.email?.[0]?.toUpperCase()}</AvatarFallback>
            </Avatar>
            <div className="flex-1 min-w-0">
              <p className="text-sm font-medium truncate">{session?.user?.name || 'User'}</p>
              <p className="text-xs text-muted-foreground truncate">{session?.user?.email}</p>
            </div>
          </div>
          <DropdownMenu>
            <DropdownMenuTrigger asChild>
              <Button variant="ghost" className="w-full justify-start mt-2 px-3 py-2">
                <Settings className="h-4 w-4 mr-2" />
                Account
                <ChevronDown className="ml-auto h-4 w-4" />
              </Button>
            </DropdownMenuTrigger>
            <DropdownMenuContent align="end" className="w-48">
              <DropdownMenuItem asChild>
                <Link href="/settings" className="flex items-center gap-2">
                  <Settings className="h-4 w-4" />
                  Settings
                </Link>
              </DropdownMenuItem>
              <DropdownMenuItem asChild>
                <Link href="/settings#billing" className="flex items-center gap-2">
                  <DollarSign className="h-4 w-4" />
                  Billing
                </Link>
              </DropdownMenuItem>
              <DropdownMenuSeparator />
              <DropdownMenuItem className="text-destructive" onClick={() => fetch('/api/auth/signout', { method: 'POST' }).then(() => router.push('/'))}>
                <LogOut className="h-4 w-4 mr-2" />
                Sign Out
              </DropdownMenuItem>
            </DropdownMenuContent>
          </DropdownMenu>
        </div>
      </aside>

      {/* Main Content */}
      <main className="flex-1 p-6 md:p-8 lg:p-10">
        {/* Header */}
        <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-4 mb-8">
          <div>
            <h1 className="text-3xl font-bold">My Contracts</h1>
            <p className="text-muted-foreground mt-1">
              {filteredContracts.length} contract{filteredContracts.length !== 1 ? 's' : ''} 
              {contracts.length > filteredContracts.length ? ` (filtered from ${contracts.length})` : ''}
            </p>
          </div>
          <Dialog open={showUploadDialog} onOpenChange={setShowUploadDialog}>
            <DialogTrigger asChild>
              <Button className="gap-2" size="lg">
                <Plus className="h-4 w-4" />
                Upload Contract
              </Button>
            </DialogTrigger>
            <DialogContent className="max-w-2xl">
              <DialogHeader>
                <DialogTitle>Upload Contract for Analysis</DialogTitle>
              </DialogHeader>
              <div className="space-y-4 py-4">
                <div className="space-y-2">
                  <Label htmlFor="title">Contract Title</Label>
                  <Input
                    id="title"
                    value={contractTitle}
                    onChange={(e) => setContractTitle(e.target.value)}
                    placeholder="e.g., NDA with Acme Corp"
                  />
                </div>
                <div className="space-y-2">
                  <Label>Contract File</Label>
                  <div
                    className={cn(
                      'border-2 border-dashed rounded-lg p-8 text-center transition-colors',
                      selectedFile ? 'border-primary bg-primary/5' : 'border-muted-foreground/25 hover:border-primary/50'
                    )}
                    onClick={() => document.getElementById('file-input')?.click()}
                    onDragOver={(e) => { e.preventDefault(); e.currentTarget.classList.add('border-primary', 'bg-primary/5'); }}
                    onDragLeave={(e) => { e.currentTarget.classList.remove('border-primary', 'bg-primary/5'); }}
                    onDrop={(e) => {
                      e.preventDefault();
                      e.currentTarget.classList.remove('border-primary', 'bg-primary/5');
                      const file = e.dataTransfer.files[0];
                      if (file) handleFileSelect(file);
                    }}
                  >
                    <input
                      id="file-input"
                      type="file"
                      accept=".pdf,.docx,.txt,.md"
                      onChange={(e) => {
                        const file = e.target.files?.[0];
                        if (file) handleFileSelect(file);
                      }}
                      className="hidden"
                    />
                    {selectedFile ? (
                      <div className="flex items-center justify-center gap-4">
                        <FileText className="h-10 w-10 text-primary" />
                        <div className="text-left">
                          <p className="font-medium">{selectedFile.name}</p>
                          <p className="text-sm text-muted-foreground">{formatBytes(selectedFile.size)}</p>
                        </div>
                        <Button variant="ghost" size="icon" onClick={(e) => { e.stopPropagation(); setSelectedFile(null); }}>
                          <X className="h-4 w-4" />
                        </Button>
                      </div>
                    ) : (
                      <>
                        <Upload className="h-10 w-10 text-muted-foreground mx-auto mb-2" />
                        <p className="text-muted-foreground">Drag & drop or click to select</p>
                        <p className="text-xs text-muted-foreground">PDF, DOCX, TXT, MD · Max 10MB</p>
                      </>
                    )}
                  </div>
                </div>
                {isUploading && (
                  <div className="space-y-2">
                    <div className="flex justify-between text-sm">
                      <span>Uploading & analyzing...</span>
                      <span>{uploadProgress}%</span>
                    </div>
                    <Progress value={uploadProgress} />
                  </div>
                )}
              </div>
              <DialogFooter>
                <Button variant="outline" onClick={() => setShowUploadDialog(false)} disabled={isUploading}>
                  Cancel
                </Button>
                <Button onClick={handleUpload} disabled={isUploading || !selectedFile}>
                  {isUploading ? 'Analyzing...' : 'Analyze Contract'}
                </Button>
              </DialogFooter>
            </DialogContent>
          </Dialog>
        </div>

        {/* Filters */}
        <div className="flex flex-col sm:flex-row gap-4 mb-6">
          <div className="relative flex-1">
            <Search className="absolute left-3 top-1/2 -translate-y-1/2 h-4 w-4 text-muted-foreground" />
            <Input
              placeholder="Search contracts..."
              value={searchQuery}
              onChange={(e) => setSearchQuery(e.target.value)}
              className="pl-10"
            />
          </div>
          <select
            value={statusFilter}
            onChange={(e) => setStatusFilter(e.target.value)}
            className="flex h-10 w-full sm:w-48 items-center justify-between rounded-md border border-input bg-background px-3 py-2 text-sm ring-offset-background focus:outline-none focus:ring-2 focus:ring-ring focus:ring-offset-2 disabled:cursor-not-allowed disabled:opacity-50 appearance-none bg-no-repeat bg-right"
            style={{ backgroundImage: `url("data:image/svg+xml,%3csvg xmlns='http://www.w3.org/2000/svg' fill='none' viewBox='0 0 20 20'%3e%3cpath stroke='%236b7280' stroke-linecap='round' stroke-linejoin='round' stroke-width='1.5' d='M6 8l4 4 4-4'/%3e%3c/svg%3e")`, backgroundSize: '1.5rem 1.5rem', backgroundPosition: 'right 0.5rem center', paddingRight: '2.5rem' }}
          >
            <option value="">All Status</option>
            <option value="COMPLETED">Completed</option>
            <option value="PROCESSING">Processing</option>
            <option value="FAILED">Failed</option>
            <option value="UPLOADED">Uploaded</option>
          </select>
        </div>

        {/* Contracts List */}
        {filteredContracts.length === 0 ? (
          <Card className="text-center py-16">
            <CardContent>
              <FileText className="h-16 w-16 text-muted-foreground/50 mx-auto mb-4" />
              <h3 className="text-lg font-semibold mb-2">No contracts yet</h3>
              <p className="text-muted-foreground mb-6">Upload your first contract to get AI-powered analysis</p>
              <Button onClick={() => setShowUploadDialog(true)} className="gap-2">
                <Plus className="h-4 w-4" />
                Upload Contract
              </Button>
            </CardContent>
          </Card>
        ) : (
          <div className="space-y-4">
            {filteredContracts.map((contract) => (
              <ContractCard
                key={contract.id}
                contract={contract}
                onDelete={handleDelete}
                onView={() => router.push(`/contracts/${contract.id}`)}
              />
            ))}
          </div>
        )}

        {/* Usage Bar */}
        {session && (
          <UsageBar role={session!.user.role} />
        )}
      </main>
    </div>
  );
}

function Sidebar() {
  return null; // Sidebar is inline in main component
}

function ContractCard({ contract, onDelete, onView }: { contract: Contract; onDelete: (id: string) => void; onView: () => void }) {
  const review = contract.reviews?.[0];
  const riskLevel = review?.riskLevel || 'UNKNOWN';
  const score = review?.overallScore;

  return (
    <Card className="hover:shadow-md transition-shadow">
      <CardContent className="p-4 sm:p-6">
        <div className="flex flex-col sm:flex-row sm:items-center gap-4">
          <div className="flex-1 min-w-0">
            <div className="flex items-center gap-3 flex-wrap">
              <h3 className="font-semibold truncate">{contract.title}</h3>
              <Badge variant="outline" className={getStatusColor(contract.status)}>
                {contract.status}
              </Badge>
              {review && (
                <>
                  <Badge className={getRiskColor(riskLevel)}>
                    {riskLabels[riskLevel as keyof typeof riskLabels] || riskLevel}
                  </Badge>
                  {review.isMock && (
                    <Badge variant="destructive" className="gap-1">
                      <TriangleAlert className="h-3 w-3" />
                      DEMO MODE
                    </Badge>
                  )}
                </>
              )}
            </div>
            <p className="text-sm text-muted-foreground mt-1 truncate">{contract.originalName}</p>
            <p className="text-xs text-muted-foreground mt-1">
              {formatDate(contract.createdAt)} · {formatBytes(contract.fileSize)}
              {review && ` · ${review.clauses ? JSON.parse(review.clauses).length : 0} clauses analyzed`}
            </p>
          </div>
          <div className="flex items-center gap-2 sm:ml-auto">
            {review && score !== undefined && (
              <div className="w-32">
                <div className="flex justify-between text-xs mb-1">
                  <span>Safety Score</span>
                  <span className={cn('font-semibold', getScoreColor(score))}>{score}/100</span>
                </div>
                <Progress value={score} className="h-2" />
              </div>
            )}
            <DropdownMenu>
              <DropdownMenuTrigger asChild>
                <Button variant="ghost" size="icon" className="h-8 w-8">
                  <MoreVertical className="h-4 w-4" />
                </Button>
              </DropdownMenuTrigger>
              <DropdownMenuContent align="end">
                <DropdownMenuItem asChild onClick={onView}>
                  <Link href={`/contracts/${contract.id}`} onClick={(e) => e.preventDefault()}>
                    <Eye className="h-4 w-4 mr-2" />
                    View Analysis
                  </Link>
                </DropdownMenuItem>
                <DropdownMenuItem asChild>
                  <a href={contract.filePath} download={contract.originalName}>
                    <Download className="h-4 w-4 mr-2" />
                    Download Original
                  </a>
                </DropdownMenuItem>
                {review && (
                  <DropdownMenuItem>
                    <Button variant="ghost" className="w-full justify-start gap-2" onClick={() => exportReport(contract, review)}>
                      <FileText className="h-4 w-4" />
                      Export Report (PDF)
                    </Button>
                  </DropdownMenuItem>
                )}
                <DropdownMenuSeparator />
                <DropdownMenuItem className="text-destructive" onClick={() => onDelete(contract.id)}>
                  <Trash2 className="h-4 w-4 mr-2" />
                  Delete
                </DropdownMenuItem>
              </DropdownMenuContent>
            </DropdownMenu>
          </div>
        </div>
      </CardContent>
    </Card>
  );
}

function exportReport(contract: Contract, review: Review) {
  const clauses = JSON.parse(review.clauses || '[]') as Clause[];
  const findings = JSON.parse(review.keyFindings || '[]') as string[];
  const recommendations = JSON.parse(review.recommendations || '[]') as string[];
  const tips = JSON.parse(review.negotiationTips || '[]') as string[];

  const content = `
CONTRACT ANALYSIS REPORT
========================
Contract: ${contract.title}
Original File: ${contract.originalName}
Analyzed: ${formatDate(contract.createdAt)}
Risk Level: ${review.riskLevel}
Safety Score: ${review.overallScore}/100

SUMMARY
=======
${review.summary}

PLAIN ENGLISH SUMMARY
=====================
${review.plainEnglish}

KEY FINDINGS
============
${findings.map((f: string, i: number) => `${i + 1}. ${f}`).join('\n')}

CLAUSE ANALYSIS
===============
${clauses.map((c: Clause, i: number) => `
${i + 1}. ${c.title} [${c.riskLevel}]
   Excerpt: ${c.originalText}
   Explanation: ${c.explanation}
   Suggestion: ${c.suggestion}
`).join('\n')}

RECOMMENDATIONS
===============
${recommendations.map((r: string, i: number) => `${i + 1}. ${r}`).join('\n')}

NEGOTIATION TIPS
================
${tips.map((t: string, i: number) => `${i + 1}. ${t}`).join('\n')}

---
Generated by ContractLens AI
Not legal advice. Consult an attorney for legal decisions.
  `.trim();

  const blob = new Blob([content], { type: 'text/plain' });
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = `${contract.title.replace(/[^a-z0-9]/gi, '_')}_analysis.txt`;
  a.click();
  URL.revokeObjectURL(url);
}

function UsageBar({ role }: { role: string }) {
  const limits: Record<string, { reviews: number; pages: number }> = {
    FREE: { reviews: 3, pages: 10 },
    PRO: { reviews: 50, pages: 100 },
    ENTERPRISE: { reviews: 500, pages: 1000 },
  };
  const limit = limits[role] || limits.FREE;

  return (
    <Card className="mt-8 border-primary/20">
      <CardContent className="pt-6">
        <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-4">
          <div className="flex items-center gap-3">
            <div className="p-2 bg-primary/10 rounded-lg">
              <Brain className="h-5 w-5 text-primary" />
            </div>
            <div>
              <p className="font-medium">Your {role} Plan</p>
              <p className="text-sm text-muted-foreground">
                {limit.reviews} reviews/month · {limit.pages} pages max per contract
              </p>
            </div>
          </div>
          {role === 'FREE' && (
            <Button asChild variant="outline" size="sm">
              <Link href="/pricing">
                Upgrade to Pro
                <ChevronDown className="h-4 w-4 ml-2" />
              </Link>
            </Button>
          )}
        </div>
      </CardContent>
    </Card>
  );
}