import { PrismaClient } from '@prisma/client';
const prisma = new PrismaClient();

const contracts = await prisma.contract.findMany({
  include: { reviews: true }
});
console.log('Contracts:', JSON.stringify(contracts, null, 2));

const reviews = await prisma.review.findMany();
console.log('Reviews:', JSON.stringify(reviews, null, 2));

const usage = await prisma.usage.findMany();
console.log('Usage:', JSON.stringify(usage, null, 2));

await prisma.$disconnect();