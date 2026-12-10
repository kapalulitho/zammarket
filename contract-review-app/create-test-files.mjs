import fs from 'fs';
import path from 'path';
import { PDFDocument } from 'pdf-lib';
import { Document, Packer, Paragraph, TextRun } from 'docx';

async function createPDF(text, outputPath) {
  const pdfDoc = await PDFDocument.create();
  const page = pdfDoc.addPage();
  const { width, height } = page.getSize();
  const fontSize = 11;
  const lineHeight = 14;
  const margin = 50;
  const maxWidth = width - 2 * margin;
  
  const lines = text.split('\n');
  let y = height - margin;
  
  for (const line of lines) {
    if (y < margin) {
      pdfDoc.addPage();
      y = height - margin;
    }
    const words = line.split(' ');
    let currentLine = '';
    for (const word of words) {
      const testLine = currentLine + (currentLine ? ' ' : '') + word;
      if (testLine.length * (fontSize * 0.6) > maxWidth && currentLine) {
        page.drawText(currentLine, { x: margin, y, size: fontSize });
        y -= lineHeight;
        currentLine = word;
      } else {
        currentLine = testLine;
      }
    }
    if (currentLine) {
      page.drawText(currentLine, { x: margin, y, size: fontSize });
      y -= lineHeight;
    }
  }
  
  const pdfBytes = await pdfDoc.save();
  fs.writeFileSync(outputPath, pdfBytes);
  console.log(`Created PDF: ${outputPath}`);
}

function createDOCX(text, outputPath) {
  const paragraphs = text.split('\n').map(line => 
    new Paragraph({
      children: [new TextRun({ text: line, size: 22 })],
      spacing: { after: 120 }
    })
  );
  
  const doc = new Document({
    sections: [{ properties: {}, children: paragraphs }]
  });
  
  return Packer.toBuffer(doc).then(buffer => {
    fs.writeFileSync(outputPath, buffer);
    console.log(`Created DOCX: ${outputPath}`);
  });
}

async function main() {
  const testDir = path.join(process.cwd(), 'test-contracts');
  const ndaText = fs.readFileSync(path.join(testDir, 'sample-nda.txt'), 'utf8');
  const servicesText = fs.readFileSync(path.join(testDir, 'sample-services-agreement.txt'), 'utf8');

  await createPDF(ndaText, path.join(testDir, 'sample-nda.pdf'));
  await createDOCX(servicesText, path.join(testDir, 'sample-services-agreement.docx'));
}

main().catch(console.error);