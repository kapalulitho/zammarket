import OpenAI from 'openai';

const openai = new OpenAI({
  apiKey: process.env.OPENAI_API_KEY,
});

export interface ContractAnalysis {
  overallScore: number;
  riskLevel: 'LOW' | 'MEDIUM' | 'HIGH' | 'CRITICAL';
  summary: string;
  keyFindings: string[];
  clauses: ClauseAnalysis[];
  recommendations: string[];
  plainEnglish: string;
  negotiationTips: string[];
  isMock: boolean;
}

export interface ClauseAnalysis {
  title: string;
  originalText: string;
  riskLevel: 'LOW' | 'MEDIUM' | 'HIGH' | 'CRITICAL';
  explanation: string;
  suggestion: string;
}

const SYSTEM_PROMPT = `You are an expert contract attorney specializing in reviewing contracts for small businesses and freelancers. 
Your job is to analyze contracts and provide clear, actionable insights.

Analyze the contract and return a JSON object with the following structure:
{
  "overallScore": number (0-100, higher is better/safer),
  "riskLevel": "LOW" | "MEDIUM" | "HIGH" | "CRITICAL",
  "summary": "2-3 sentence executive summary",
  "keyFindings": ["finding1", "finding2", ...],
  "clauses": [
    {
      "title": "Clause title",
      "originalText": "Relevant excerpt from contract",
      "riskLevel": "LOW" | "MEDIUM" | "HIGH" | "CRITICAL",
      "explanation": "Plain English explanation of what this means",
      "suggestion": "Specific negotiation suggestion or redline"
    }
  ],
  "recommendations": ["recommendation1", "recommendation2", ...],
  "plainEnglish": "Full contract summary in plain English",
  "negotiationTips": ["tip1", "tip2", ...]
}

Focus on:
- Liability and indemnification clauses
- Termination and renewal terms
- Payment terms and late fees
- Intellectual property ownership
- Confidentiality and non-compete
- Dispute resolution and jurisdiction
- Auto-renewal clauses
- Limitation of liability
- Force majeure
- Data privacy and security

Be thorough but concise. Flag anything unusual, one-sided, or potentially harmful to the small business/freelancer.`;

export async function analyzeContract(content: string): Promise<ContractAnalysis> {
  if (!process.env.OPENAI_API_KEY || process.env.OPENAI_API_KEY === 'your-openai-api-key') {
    const mockResult = getMockAnalysis(content);
    return { ...mockResult, isMock: true };
  }

  try {
    const completion = await openai.chat.completions.create({
      model: 'gpt-4o-mini',
      messages: [
        { role: 'system', content: SYSTEM_PROMPT },
        { role: 'user', content: `Analyze this contract:\n\n${content.slice(0, 15000)}` },
      ],
      response_format: { type: 'json_object' },
      temperature: 0.1,
      max_tokens: 4000,
    });

    const result = JSON.parse(completion.choices[0].message.content || '{}');
    const validated = validateAnalysis(result);
    return { ...validated, isMock: false };
  } catch (error) {
    console.error('OpenAI analysis failed:', error);
    const mockResult = getMockAnalysis(content);
    return { ...mockResult, isMock: true };
  }
}

function validateAnalysis(data: Record<string, unknown>): ContractAnalysis {
  return {
    overallScore: Math.max(0, Math.min(100, (data.overallScore as number) || 50)),
    riskLevel: ['LOW', 'MEDIUM', 'HIGH', 'CRITICAL'].includes(data.riskLevel as string) ? data.riskLevel as 'LOW' | 'MEDIUM' | 'HIGH' | 'CRITICAL' : 'MEDIUM',
    summary: (data.summary as string) || 'Analysis completed.',
    keyFindings: Array.isArray(data.keyFindings) ? data.keyFindings as string[] : [],
    clauses: Array.isArray(data.clauses) ? data.clauses.map((c: Record<string, unknown>) => ({
      title: (c.title as string) || 'Clause',
      originalText: (c.originalText as string) || '',
      riskLevel: ['LOW', 'MEDIUM', 'HIGH', 'CRITICAL'].includes(c.riskLevel as string) ? c.riskLevel as 'LOW' | 'MEDIUM' | 'HIGH' | 'CRITICAL' : 'MEDIUM',
      explanation: (c.explanation as string) || '',
      suggestion: (c.suggestion as string) || '',
    })) : [],
    recommendations: Array.isArray(data.recommendations) ? data.recommendations as string[] : [],
    plainEnglish: (data.plainEnglish as string) || 'Summary not available.',
    negotiationTips: Array.isArray(data.negotiationTips) ? data.negotiationTips as string[] : [],
    isMock: false,
  };
}

function getMockAnalysis(content: string): ContractAnalysis {
  const lowerContent = content.toLowerCase();
  
  const clauses: ClauseAnalysis[] = [];
  let riskLevel: 'LOW' | 'MEDIUM' | 'HIGH' | 'CRITICAL' = 'LOW';
  let overallScore = 75;

  if (lowerContent.includes('indemnif')) {
    clauses.push({
      title: 'Indemnification Clause',
      originalText: 'Party shall indemnify and hold harmless...',
      riskLevel: 'HIGH',
      explanation: 'You may be responsible for the other party\'s legal costs and damages, even for their own negligence.',
      suggestion: 'Limit indemnification to your own negligence or willful misconduct. Add a cap on liability.',
    });
    riskLevel = 'HIGH';
    overallScore -= 20;
  }

  if (lowerContent.includes('auto-renew') || lowerContent.includes('automatic renewal')) {
    clauses.push({
      title: 'Auto-Renewal Clause',
      originalText: 'This agreement shall automatically renew...',
      riskLevel: 'MEDIUM',
      explanation: 'Contract renews automatically unless you give notice (often 30-90 days in advance).',
      suggestion: 'Negotiate for opt-in renewal or at least 60-day notice period. Calendar the deadline.',
    });
    if (riskLevel === 'LOW') riskLevel = 'MEDIUM';
    overallScore -= 10;
  }

  if (lowerContent.includes('non-compete') || lowerContent.includes('non compete')) {
    clauses.push({
      title: 'Non-Compete Clause',
      originalText: 'Employee/Contractor agrees not to compete...',
      riskLevel: 'HIGH',
      explanation: 'May prevent you from working in your field for months/years after contract ends.',
      suggestion: 'Limit geographic scope, duration (max 6-12 months), and specific activities. Many states limit enforceability.',
    });
    riskLevel = 'HIGH';
    overallScore -= 15;
  }

  if (lowerContent.includes('limitation of liability') || lowerContent.includes('limitation of liability')) {
    clauses.push({
      title: 'Limitation of Liability',
      originalText: 'Liability shall not exceed...',
      riskLevel: 'MEDIUM',
      explanation: 'Caps the maximum damages you can recover. Often excludes consequential damages.',
      suggestion: 'Ensure cap is reasonable (e.g., 12 months fees). Carve out IP infringement, confidentiality, and willful misconduct.',
    });
    overallScore -= 5;
  }

  if (lowerContent.includes('jurisdiction') || lowerContent.includes('governing law')) {
    clauses.push({
      title: 'Jurisdiction / Governing Law',
      originalText: 'This agreement shall be governed by the laws of...',
      riskLevel: 'LOW',
      explanation: 'Disputes must be resolved in a specific state/country court. Can be expensive if far away.',
      suggestion: 'Negotiate for your home jurisdiction or neutral venue. Consider arbitration for cost savings.',
    });
  }

  if (lowerContent.includes('confidential') && !lowerContent.includes('mutual')) {
    clauses.push({
      title: 'Confidentiality (One-Way)',
      originalText: 'Receiving party shall keep confidential...',
      riskLevel: 'MEDIUM',
      explanation: 'Only you are bound to keep information confidential. The other party has no obligation.',
      suggestion: 'Request mutual confidentiality. Define what constitutes confidential information clearly.',
    });
    overallScore -= 5;
  }

  if (lowerContent.includes('intellectual property') || lowerContent.includes('ip ') || lowerContent.includes('work product')) {
    clauses.push({
      title: 'Intellectual Property Ownership',
      originalText: 'All work product shall be the exclusive property of...',
      riskLevel: 'HIGH',
      explanation: 'You may lose ownership of everything you create, including pre-existing tools and methodologies.',
      suggestion: 'Carve out pre-existing IP, tools, and methodologies. License back what you need for your business.',
    });
    riskLevel = 'HIGH';
    overallScore -= 15;
  }

  if (lowerContent.includes('termination for convenience') || lowerContent.includes('terminate at any time')) {
    clauses.push({
      title: 'Termination for Convenience',
      originalText: 'Either party may terminate at any time...',
      riskLevel: 'MEDIUM',
      explanation: 'Client can fire you at any time without cause, potentially leaving you unpaid for work done.',
      suggestion: 'Require payment for all work completed plus a kill fee (e.g., 2 weeks notice or 50% of remaining).',
    });
    overallScore -= 10;
  }

  if (clauses.length === 0) {
    clauses.push({
      title: 'General Review',
      originalText: 'Contract reviewed for standard terms.',
      riskLevel: 'LOW',
      explanation: 'No major red flags detected in initial scan. Full legal review still recommended.',
      suggestion: 'Consider having an attorney review for your specific situation.',
    });
  }

  const keyFindings = clauses
    .filter(c => c.riskLevel === 'HIGH' || c.riskLevel === 'CRITICAL')
    .map(c => c.title);
  
  if (keyFindings.length === 0) {
    keyFindings.push('No critical issues found');
  }

  return {
    overallScore: Math.max(0, Math.min(100, overallScore)),
    riskLevel,
    summary: `This contract contains ${clauses.length} notable clauses. ${clauses.filter(c => c.riskLevel === 'HIGH' || c.riskLevel === 'CRITICAL').length} high-risk items require attention before signing.`,
    keyFindings,
    clauses,
    recommendations: [
      'Have an attorney review high-risk clauses before signing',
      'Negotiate mutual terms where agreement is one-sided',
      'Calendar all notice deadlines (renewal, termination)',
      'Keep a copy of the signed agreement',
    ],
    plainEnglish: `In plain English: This contract outlines the terms of your engagement. Key things to watch: ${clauses.slice(0, 3).map(c => c.title).join(', ')}. The overall risk level is ${riskLevel.toLowerCase()}.`,
    negotiationTips: [
      'Start with "I\'d like to propose a few changes to make this work better for both of us"',
      'Focus on the 2-3 most critical changes, not everything',
      'Offer compromises: "If you can adjust the indemnification cap, I\'m flexible on the notice period"',
      'Get everything in writing - email confirmations count',
    ],
    isMock: true,
  };
}