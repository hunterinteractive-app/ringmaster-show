import {
  Duplex,
  PDFDocument,
  PrintScaling,
  rgb,
  StandardFonts,
} from "npm:pdf-lib@1.17.1";

export const narbcCommentCardUrl =
  "https://nationalangorarabbitbreeders.com/assets/images/comment-card-pdf.pdf";
const templateChecksum =
  "ad847bbed32b097a7a697771f6f89d1a4bc6e609a6293361068e7b6cc5aeacec";

export interface WsgRegistration {
  offering_id: string;
  kind: string;
  exhibitor_id: string;
  exhibitor_number: number;
  approval_status: string;
  registration_data?: { category?: string } | null;
  result?: { status?: string } | null;
}

interface CommentCard {
  exhibitorNumber: number;
  entryNumber: number;
  totalEntries: number;
  classCode: string;
}

// The registration RPC returns entries in registration order.
export function wsgCommentCards(
  rows: WsgRegistration[],
  offeringId: string,
): CommentCard[] {
  const groups = new Map<string, WsgRegistration[]>();
  for (const row of rows) {
    if (
      row.kind !== "contest" || row.offering_id !== offeringId ||
      row.approval_status !== "accepted" ||
      ["absent", "withdrawn"].includes(row.result?.status ?? "")
    ) continue;
    const groupKey = JSON.stringify([
      row.exhibitor_id,
      row.registration_data?.category ?? "",
    ]);
    const group = groups.get(groupKey);
    if (group) group.push(row);
    else groups.set(groupKey, [row]);
  }

  return [...groups.values()].sort((a, b) =>
    a[0].exhibitor_number - b[0].exhibitor_number
  ).flatMap((entries) =>
    entries.map((entry, index) => ({
      exhibitorNumber: entry.exhibitor_number,
      entryNumber: index + 1,
      totalEntries: entries.length,
      classCode: (entry.registration_data?.category ?? "").split(" · ", 1)[0],
    }))
  );
}

async function fetchTemplate(): Promise<Uint8Array> {
  const response = await fetch(narbcCommentCardUrl, {
    redirect: "error",
    signal: AbortSignal.timeout(12000),
  });
  if (!response.ok) throw new Error("The NARBC comment card is unavailable.");
  const bytes = new Uint8Array(await response.arrayBuffer());
  const hash = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes));
  const checksum = Array.from(
    hash,
    (byte) => byte.toString(16).padStart(2, "0"),
  )
    .join("");
  if (checksum !== templateChecksum) {
    throw new Error("The NARBC comment card layout has changed.");
  }
  return bytes;
}

export async function renderWsgCommentCards(
  cards: CommentCard[],
  template?: Uint8Array,
): Promise<Uint8Array> {
  const form = await PDFDocument.load(template ?? await fetchTemplate());
  const pdf = await PDFDocument.create();
  const [frontArt, backArt] = await pdf.embedPages(form.getPages());
  const preferences = pdf.catalog.getOrCreateViewerPreferences();
  preferences.setDuplex(Duplex.DuplexFlipShortEdge);
  preferences.setPrintScaling(PrintScaling.None);
  const font = await pdf.embedFont(StandardFonts.HelveticaBold);
  const cardsPerSheet = 3;
  const columnWidth = 226.8;

  for (let index = 0; index < cards.length; index += cardsPerSheet) {
    const front = pdf.addPage([frontArt.width, frontArt.height]);
    const back = pdf.addPage([backArt.width, backArt.height]);
    front.drawPage(frontArt);
    back.drawPage(backArt);
    const sheet = cards.slice(index, index + cardsPerSheet);
    for (const [column, card] of sheet.entries()) {
      const fields = [
        { value: card.classCode, left: 211, width: 54, y: 505 },
        { value: card.exhibitorNumber, left: 125, width: 37, y: 72 },
        { value: card.entryNumber, left: 195, width: 27, y: 72 },
        { value: card.totalEntries, left: 238, width: 27, y: 72 },
      ];
      for (const { value, left, width, y } of fields) {
        const text = String(value).replace(/[^ -~]/g, " ").trim();
        if (!text) continue;
        const maxSize = 10;
        const size = Math.min(
          maxSize,
          (width - 2) / font.widthOfTextAtSize(text, 1),
        );
        front.drawText(text, {
          x: column * columnWidth + left +
            (width - font.widthOfTextAtSize(text, size)) / 2,
          y,
          size,
          font,
        });
      }
    }
    for (let unused = sheet.length; unused < cardsPerSheet; unused++) {
      // Short-edge duplex mirrors the card columns across the back.
      for (
        const [page, column] of [
          [front, unused],
          [back, cardsPerSheet - 1 - unused],
        ] as const
      ) {
        page.drawRectangle({
          x: 55 + column * columnWidth,
          y: 0,
          width: columnWidth,
          height: page.getHeight(),
          color: rgb(1, 1, 1),
        });
      }
    }
  }
  return pdf.save();
}
