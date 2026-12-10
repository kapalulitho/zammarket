import { extractText } from 'unpdf';
import * as fs from 'fs/promises';

async function test() {
  const buffer = await fs.readFile('C:/Users/kapalu/Documents/ZamMarket/contract-review-app/test-contracts/sample-nda.pdf');
  console.log('Buffer length:', buffer.length);
  console.log('First bytes:', buffer.subarray(0, 10));
  
  try {
    const { text } = await extractText(buffer, { mergePages: true });
    console.log('Extracted text:', text.substring(0, 500));
  } catch (e) {
    console.log('Error:', e.message);
    console.log('Stack:', e.stack);
  }
}

test();