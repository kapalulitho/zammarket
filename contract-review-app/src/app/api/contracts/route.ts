import { NextRequest, NextResponse } from 'next/server';
import { auth } from '@/lib/auth';
import { prisma } from '@/lib/prisma';
import { checkAndIncrementUsage } from '@/lib/usage';
import { extractTextFromFile, validateFileType, validateFileMagicBytes } from '@/lib/file-processor';
import { analyzeContract } from '@/lib/ai';
import { checkRateLimit, createRateLimitResponse, rateLimiters } from '@/lib/rate-limit';
import { storage, generateUniqueFileName } from '@/lib/storage';
import * as fs from 'fs/promises';
import * as path from 'path';

const MAX_FILE_SIZE = 10 * 1024 * 1024; // 10MB

function getClientIp(request: NextRequest): string {
  const forwarded = request.headers.get('x-forwarded-for');
  if (forwarded) return forwarded.split(',')[0].trim();
  return request.headers.get('x-real-ip') || 'unknown';
}

export async function POST(request: NextRequest) {
  // Rate limiting for uploads
  const clientIp = getClientIp(request);
  const rateLimitResult = await checkRateLimit(`upload:${clientIp}`, rateLimiters.upload);
  if (!rateLimitResult.success) {
    return createRateLimitResponse(rateLimitResult);
  }

  try {
    const session = await auth();
    if (!session?.user?.id) {
      return NextResponse.json({ error: 'Unauthorized' }, { status: 401 });
    }

    const formData = await request.formData();
    const file = formData.get('file') as File;
    const title = formData.get('title') as string || file.name;

    if (!file) {
      return NextResponse.json({ error: 'No file provided' }, { status: 400 });
    }

    if (!validateFileType(file.name, file.type)) {
      return NextResponse.json({ error: 'Invalid file type. Supported: PDF, DOCX, TXT, MD' }, { status: 400 });
    }

    if (file.size > MAX_FILE_SIZE) {
      return NextResponse.json({ error: 'File too large. Max 10MB.' }, { status: 400 });
    }

    const pages = Math.ceil(file.size / 1024);
    const usageCheck = await checkAndIncrementUsage(session.user.id, session.user.role as 'FREE' | 'PRO' | 'ENTERPRISE', pages);
    if (!usageCheck.allowed) {
      return NextResponse.json(
        { error: usageCheck.error || 'Monthly limit reached', details: usageCheck },
        { status: 429 }
      );
    }

    const buffer = Buffer.from(await file.arrayBuffer());
    
    // Validate file content using magic bytes
    const magicBytesValidation = validateFileMagicBytes(buffer, file.name);
    if (!magicBytesValidation.valid) {
      return NextResponse.json({ error: magicBytesValidation.error || 'Invalid file content' }, { status: 400 });
    }

    const fileName = await generateUniqueFileName(file.name);
    await storage.upload(fileName, buffer, file.type);

    // For text extraction, we need a temporary file
    const tempDir = path.join(process.cwd(), 'tmp');
    await fs.mkdir(tempDir, { recursive: true });
    const tempFilePath = path.join(tempDir, fileName);
    await fs.writeFile(tempFilePath, buffer);

    const extracted = await extractTextFromFile(tempFilePath);

    // Clean up temp file
    await fs.unlink(tempFilePath).catch(() => {});

    const contract = await prisma.contract.create({
      data: {
        userId: session.user.id,
        title,
        originalName: file.name,
        fileType: file.type,
        fileSize: file.size,
        filePath: fileName,
        content: extracted.text,
        status: 'PROCESSING',
      },
    });

    const analysis = await analyzeContract(extracted.text);

    const review = await prisma.review.create({
      data: {
        contractId: contract.id,
        userId: session.user.id,
        overallScore: analysis.overallScore,
        riskLevel: analysis.riskLevel,
        summary: analysis.summary,
        keyFindings: JSON.stringify(analysis.keyFindings),
        clauses: JSON.stringify(analysis.clauses),
        recommendations: JSON.stringify(analysis.recommendations),
        plainEnglish: analysis.plainEnglish,
        negotiationTips: JSON.stringify(analysis.negotiationTips),
        isMock: analysis.isMock,
      },
    });

    await prisma.contract.update({
      where: { id: contract.id },
      data: { status: 'COMPLETED' },
    });

    return NextResponse.json({
      contract: { ...contract, content: undefined },
      review,
    });
  } catch (error) {
    console.error('Contract upload error:', error);
    return NextResponse.json({ error: 'Upload failed' }, { status: 500 });
  }
}

export async function GET(request: NextRequest) {
  try {
    const session = await auth();
    if (!session?.user?.id) {
      return NextResponse.json({ error: 'Unauthorized' }, { status: 401 });
    }

    const { searchParams } = new URL(request.url);
    const page = parseInt(searchParams.get('page') || '1');
    const limit = parseInt(searchParams.get('limit') || '10');
    const status = searchParams.get('status');

    const where: { userId: string; status?: string } = { userId: session.user.id };
    if (status) where.status = status;

    const [contracts, total] = await Promise.all([
      prisma.contract.findMany({
        where,
        orderBy: { createdAt: 'desc' },
        skip: (page - 1) * limit,
        take: limit,
        include: { reviews: { take: 1, orderBy: { createdAt: 'desc' } } },
      }),
      prisma.contract.count({ where }),
    ]);

    return NextResponse.json({
      contracts: contracts.map(c => ({ ...c, content: undefined })),
      pagination: { page, limit, total, pages: Math.ceil(total / limit) },
    });
  } catch (error) {
    console.error('Contracts fetch error:', error);
    return NextResponse.json({ error: 'Failed to fetch contracts' }, { status: 500 });
  }
}