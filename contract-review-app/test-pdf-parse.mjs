const namedImport = await import('pdf-parse');
console.log('PDFParse class:', typeof namedImport.PDFParse);

// Try creating instance
const parser = new namedImport.PDFParse();
console.log('Parser:', parser);

// Try using it
try {
  const result = await parser.parse(Buffer.from('%PDF-1.4\n%\xe2\xe3\xcf\xd3\n1 0 obj\n<</Type /Catalog /Pages 2 0 R>>\nendobj\n2 0 obj\n<</Type /Pages /Kids [3 0 R] /Count 1>>\nendobj\n3 0 obj\n<</Type /Page /Parent 2 0 R /MediaBox [0 0 612 792]>>\nendobj\nxref\n0 4\n0000000000 65535 f \n0000000010 00000 n \n0000000060 00000 n \n0000000117 00000 n \ntrailer\n<</Size 4 /Root 1 0 R>>\nstartxref\n170\n%%EOF'));
  console.log('Result:', result);
} catch (e) {
  console.log('Error:', e.message);
}