import * as mammoth from 'mammoth';
import * as fs from 'fs/promises';
import * as path from 'path';
import { extractText } from 'unpdf';

export interface ExtractedContent {
  text: string;
  pageCount?: number;
  wordCount: number;
}

export async function extractTextFromFile(filePath: string): Promise<ExtractedContent> {
  const extension = path.extname(filePath).toLowerCase();

  switch (extension) {
    case '.pdf':
      return extractFromPDF(filePath);
    case '.docx':
      return extractFromDOCX(filePath);
    case '.txt':
    case '.md':
      return extractFromText(filePath);
    default:
      throw new Error(`Unsupported file type: ${extension}`);
  }
}

async function extractFromPDF(filePath: string): Promise<ExtractedContent> {
  const buffer = await fs.readFile(filePath);
  const { text } = await extractText(buffer, { mergePages: true });
  return {
    text,
    wordCount: text.split(/\s+/).filter(Boolean).length,
  };
}

async function extractFromDOCX(filePath: string): Promise<ExtractedContent> {
  const buffer = await fs.readFile(filePath);
  const result = await mammoth.convertToHtml({ buffer });
  const text = result.value;
  return {
    text,
    wordCount: text.split(/\s+/).filter(Boolean).length,
  };
}

async function extractFromText(filePath: string): Promise<ExtractedContent> {
  const text = await fs.readFile(filePath, 'utf-8');
  return {
    text,
    wordCount: text.split(/\s+/).filter(Boolean).length,
  };
}

export function validateFileType(fileName: string, mimeType: string): boolean {
  const allowedExtensions = ['.pdf', '.docx', '.txt', '.md'];
  const allowedMimeTypes = [
    'application/pdf',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'text/plain',
    'text/markdown',
  ];

  const extension = path.extname(fileName).toLowerCase();
  return allowedExtensions.includes(extension) || allowedMimeTypes.includes(mimeType);
}

export function sanitizeFileName(fileName: string): string {
  return fileName
    .replace(/[^a-zA-Z0-9._-]/g, '_')
    .replace(/_+/g, '_')
    .slice(0, 255);
}

interface MagicBytesValidation {
  valid: boolean;
  error?: string;
}

export function validateFileMagicBytes(buffer: Buffer, fileName: string): MagicBytesValidation {
  const extension = path.extname(fileName).toLowerCase();
  
  if (buffer.length < 4) {
    return { valid: false, error: 'File too small to validate' };
  }

  // PDF: %PDF (0x25 0x50 0x44 0x46)
  if (extension === '.pdf') {
    if (buffer[0] === 0x25 && buffer[1] === 0x50 && buffer[2] === 0x44 && buffer[3] === 0x46) {
      return { valid: true };
    }
    return { valid: false, error: 'Invalid PDF file signature' };
  }

  // DOCX: PK\x03\x04 (ZIP-based format)
  if (extension === '.docx') {
    if (buffer[0] === 0x50 && buffer[1] === 0x4B && buffer[2] === 0x03 && buffer[3] === 0x04) {
      return { valid: true };
    }
    return { valid: false, error: 'Invalid DOCX file signature' };
  }

  // TXT/MD: No magic bytes, but check for valid UTF-8
  if (extension === '.txt' || extension === '.md') {
    try {
      buffer.toString('utf-8');
      return { valid: true };
    } catch {
      return { valid: false, error: 'Invalid text file encoding' };
    }
  }

  return { valid: false, error: 'Unsupported file type' };
}