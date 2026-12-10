import { S3Client, PutObjectCommand, GetObjectCommand, DeleteObjectCommand, HeadObjectCommand } from '@aws-sdk/client-s3';
import { getSignedUrl } from '@aws-sdk/s3-request-presigner';
import * as fs from 'fs/promises';
import * as path from 'path';
import { randomUUID } from 'crypto';

export interface StorageProvider {
  upload(fileName: string, buffer: Buffer, contentType: string): Promise<string>;
  download(fileName: string): Promise<Buffer>;
  delete(fileName: string): Promise<void>;
  exists(fileName: string): Promise<boolean>;
  getSignedDownloadUrl(fileName: string, expiresIn?: number): Promise<string>;
}

class LocalStorageProvider implements StorageProvider {
  private uploadDir: string;

  constructor(uploadDir: string) {
    this.uploadDir = uploadDir;
  }

  async upload(fileName: string, buffer: Buffer, _contentType: string): Promise<string> {
    // eslint-disable-next-line @typescript-eslint/no-unused-vars
    const _ = _contentType;
    const filePath = path.join(this.uploadDir, fileName);
    await fs.writeFile(filePath, buffer);
    return fileName;
  }

  async download(fileName: string): Promise<Buffer> {
    const filePath = path.join(this.uploadDir, fileName);
    return fs.readFile(filePath);
  }

  async delete(fileName: string): Promise<void> {
    const filePath = path.join(this.uploadDir, fileName);
    try {
      await fs.unlink(filePath);
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== 'ENOENT') {
        throw error;
      }
    }
  }

  async exists(fileName: string): Promise<boolean> {
    const filePath = path.join(this.uploadDir, fileName);
    try {
      await fs.access(filePath);
      return true;
    } catch {
      return false;
    }
  }

  async getSignedDownloadUrl(fileName: string, _expiresIn?: number): Promise<string> {
    // eslint-disable-next-line @typescript-eslint/no-unused-vars
    const _ = _expiresIn;
    // For local storage, return a relative API path
    return `/api/contracts/download/${fileName}`;
  }
}

class S3StorageProvider implements StorageProvider {
  private client: S3Client;
  private bucket: string;
  private publicUrl?: string;

  constructor(
    endpoint: string,
    region: string,
    accessKeyId: string,
    secretAccessKey: string,
    bucket: string,
    publicUrl?: string
  ) {
    this.client = new S3Client({
      endpoint,
      region,
      credentials: {
        accessKeyId,
        secretAccessKey,
      },
    });
    this.bucket = bucket;
    this.publicUrl = publicUrl;
  }

  async upload(fileName: string, buffer: Buffer, contentType: string): Promise<string> {
    await this.client.send(new PutObjectCommand({
      Bucket: this.bucket,
      Key: fileName,
      Body: buffer,
      ContentType: contentType,
    }));
    return fileName;
  }

  async download(fileName: string): Promise<Buffer> {
    const response = await this.client.send(new GetObjectCommand({
      Bucket: this.bucket,
      Key: fileName,
    }));
    const chunks: Uint8Array[] = [];
    for await (const chunk of response.Body as AsyncIterable<Uint8Array>) {
      chunks.push(chunk);
    }
    return Buffer.concat(chunks);
  }

  async delete(fileName: string): Promise<void> {
    await this.client.send(new DeleteObjectCommand({
      Bucket: this.bucket,
      Key: fileName,
    }));
  }

  async exists(fileName: string): Promise<boolean> {
    try {
      await this.client.send(new HeadObjectCommand({
        Bucket: this.bucket,
        Key: fileName,
      }));
      return true;
    } catch {
      return false;
    }
  }

  async getSignedDownloadUrl(fileName: string, expiresIn = 3600): Promise<string> {
    const command = new GetObjectCommand({
      Bucket: this.bucket,
      Key: fileName,
    });
    return getSignedUrl(this.client, command, { expiresIn });
  }
}

function getStorageProvider(): StorageProvider {
  const s3Endpoint = process.env.S3_ENDPOINT;
  const s3Region = process.env.S3_REGION;
  const s3AccessKeyId = process.env.S3_ACCESS_KEY_ID;
  const s3SecretAccessKey = process.env.S3_SECRET_ACCESS_KEY;
  const s3Bucket = process.env.S3_BUCKET;
  const s3PublicUrl = process.env.S3_PUBLIC_URL;

  if (s3Endpoint && s3Region && s3AccessKeyId && s3SecretAccessKey && s3Bucket) {
    console.log('Using S3-compatible storage provider');
    return new S3StorageProvider(
      s3Endpoint,
      s3Region,
      s3AccessKeyId,
      s3SecretAccessKey,
      s3Bucket,
      s3PublicUrl
    );
  }

  console.log('Using local filesystem storage provider');
  const uploadDir = path.join(process.cwd(), 'private', 'uploads');
  return new LocalStorageProvider(uploadDir);
}

export const storage = getStorageProvider();

export async function generateUniqueFileName(originalName: string): Promise<string> {
  const safeName = originalName
    .replace(/[^a-zA-Z0-9._-]/g, '_')
    .replace(/_+/g, '_')
    .slice(0, 255);
  return `${randomUUID()}-${safeName}`;
}