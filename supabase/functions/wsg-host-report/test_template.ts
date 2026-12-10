import { PDFDocument } from "npm:pdf-lib@1.17.1";

export async function testTemplate(): Promise<Uint8Array> {
  const pdf = await PDFDocument.create();
  for (let page = 1; page <= 9; page++) {
    pdf.addPage([612, 792]).drawText(`Original form page ${page}`, {
      x: 36,
      y: 12,
      size: 8,
    });
  }
  return pdf.save();
}
