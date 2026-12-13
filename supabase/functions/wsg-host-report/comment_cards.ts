import {
  Duplex,
  PDFDocument,
  type PDFFont,
  type PDFPage,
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
  registration_data?: {
    category?: string;
    project_title?: string;
    wsg_display_allowed?: boolean;
  } | null;
  fields?: { id: string; label: string }[] | null;
  answers?: Record<string, unknown> | null;
  result?: { status?: string } | null;
}

interface CommentCard {
  exhibitorNumber: number;
  entryNumber: number;
  totalEntries: number;
  className: string;
  details: Record<string, string>;
}

const answerFields = [
  [
    "fiber",
    "wsg_fiber_content",
    "Fiber content (breed/color)",
    "Fiber content and percentages",
  ],
  [
    "preparation",
    "",
    "How fiber was prepared",
    "Fiber preparation or spinning notes",
  ],
  ["techniques", "", "Techniques used", "Pattern credit or construction notes"],
  ["yarnWeight", "wsg_yarn_weight", "Yarn weight"],
  ["wpi", "wsg_approx_wpi", "Approx. WPI", "Approx WPI"],
  ["yards", "wsg_yards", "Yards"],
  ["pattern", "wsg_pattern_name_and_author", "Name of pattern and author"],
  ["construction", "wsg_construction_techniques", "Construction techniques"],
] as const;

function answerText(value: unknown): string {
  return typeof value === "string" || typeof value === "number"
    ? String(value).trim()
    : "";
}

function registrationDetails(entry: WsgRegistration): Record<string, string> {
  const details: Record<string, string> = {};
  const data = entry.registration_data;
  const labels = new Map(
    entry.fields?.map(({ id, label }) => [
      label.trim().replace(/:$/, "").toLowerCase(),
      id,
    ]),
  );
  for (const [key, id, ...names] of answerFields) {
    if (
      (key === "pattern" || key === "construction") &&
      !data?.category?.startsWith("Garment ")
    ) continue;
    const ids = [id, ...names.map((name) => labels.get(name.toLowerCase()))];
    for (const answerId of ids) {
      const answer = answerId && answerText(entry.answers?.[answerId]);
      if (!answer) continue;
      details[key] = answer;
      break;
    }
  }
  if (data?.project_title?.trim()) details.endUse = data.project_title.trim();
  if (typeof data?.wsg_display_allowed === "boolean") {
    details.display = data.wsg_display_allowed ? "Yes" : "No";
  }
  return details;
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
      className: (entry.registration_data?.category ?? "").replace(" · ", "  "),
      details: registrationDetails(entry),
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

function wrapText(
  text: string,
  font: PDFFont,
  size: number,
  width: number,
): string[] {
  if (!text) return [];
  const lines: string[] = [];
  let line = "";
  for (const word of text.split(/\s+/)) {
    const next = line ? `${line} ${word}` : word;
    if (font.widthOfTextAtSize(next, size) <= width) {
      line = next;
      continue;
    }
    if (line) lines.push(line);
    line = "";
    for (const character of word) {
      if (font.widthOfTextAtSize(line + character, size) > width) {
        lines.push(line);
        line = "";
      }
      line += character;
    }
  }
  if (line) lines.push(line);
  return lines;
}

const ink = rgb(0, 0, 0);
const rule = rgb(0.36, 0.36, 0.36);
const columnWidth = 226.8;
const cardWidth = 193;

function drawCard(
  page: PDFPage,
  card: CommentCard,
  column: number,
  font: PDFFont,
  bold: PDFFont,
  printable: (value: string) => string,
): [string, string][] {
  const x = 72 + column * columnWidth;
  const extra: [string, string][] = [];

  function field(label: string, value: string | undefined, y: number, options: {
    rows?: number;
    offset?: number;
    width?: number;
    inline?: boolean;
  } = {}) {
    const { rows = 1, offset = 0, width = cardWidth, inline = false } = options;
    const labelX = x + offset;
    const labelSize = 9;
    const labelWidth = inline
      ? font.widthOfTextAtSize(label, labelSize) + 4
      : 0;
    const answerX = labelX + labelWidth;
    const answerY = inline ? y : y - 15;
    const answerWidth = width - labelWidth;
    const answer = printable(value ?? "");
    const lines = wrapText(answer, bold, 9, answerWidth);
    page.drawText(label, { x: labelX, y, size: labelSize, font, color: ink });
    if (lines.length > rows) {
      extra.push([label, answer]);
      lines.splice(rows - 1, lines.length, "See registration notes");
    }
    for (let row = 0; row < rows; row++) {
      const line = lines[row];
      const baseline = answerY - row * 15;
      if (line) {
        const size = Math.min(9, answerWidth / bold.widthOfTextAtSize(line, 1));
        page.drawText(line, {
          x: answerX,
          y: baseline,
          size,
          font: bold,
          color: ink,
        });
      } else if (!answer) {
        page.drawLine({
          start: { x: answerX, y: baseline - 2 },
          end: { x: labelX + width, y: baseline - 2 },
          thickness: 0.4,
          color: rule,
        });
      }
    }
  }

  page.drawText("(Wool: complete class name only)", {
    x,
    y: 542,
    size: 9,
    font: bold,
  });
  field("Class name", card.className, 527, { rows: 2 });
  const d = card.details;
  field("Fiber content (breed/color)", d.fiber, 480, { rows: 3 });
  field("How fiber was prepared:", d.preparation, 410, { rows: 3 });
  field("Techniques used:", d.techniques, 340, { rows: 3 });
  field("Intended end use:", d.endUse, 275, { inline: true, rows: 2 });
  if (d.yarnWeight) {
    field("Yarn weight:", d.yarnWeight, 244, { inline: true });
  } else {
    page.drawText("Yarn weight: Fine__  Medium__  Novelty__", {
      x,
      y: 244,
      size: 9,
      font,
    });
  }
  field("Approx. WPI:", d.wpi, 230, { width: 94, inline: true });
  field("Yards:", d.yards, 230, { offset: 102, width: 91, inline: true });
  page.drawText("(Garments, complete below)", {
    x,
    y: 204,
    size: 10,
    font: bold,
  });
  field("Name of pattern and author:", d.pattern, 190, { rows: 2 });
  field("Construction techniques:", d.construction, 144, { rows: 3 });
  field("Exhibitor #", String(card.exhibitorNumber), 72, {
    width: 88,
    inline: true,
  });
  field("Entry #", String(card.entryNumber), 72, {
    offset: 91,
    width: 60,
    inline: true,
  });
  field("of", String(card.totalEntries), 72, {
    offset: 155,
    width: 38,
    inline: true,
  });
  if (d.display) field("Display allowed:", d.display, 52, { inline: true });
  return extra;
}

function drawRegistrationNotes(
  pdf: PDFDocument,
  card: CommentCard,
  extra: [string, string][],
  font: PDFFont,
  bold: PDFFont,
  printable: (value: string) => string,
) {
  function startPage(): { page: PDFPage; y: number } {
    const page = pdf.addPage([792, 612]);
    page.drawText("WSG registration notes", {
      x: 48,
      y: 562,
      size: 16,
      font: bold,
    });
    const heading =
      `Exhibitor #${card.exhibitorNumber}  |  Entry ${card.entryNumber} of ${card.totalEntries}  |  ${card.className}`;
    let y = 540;
    for (const line of wrapText(printable(heading), bold, 10, 696)) {
      page.drawText(line, { x: 48, y, size: 10, font: bold });
      y -= 14;
    }
    return { page, y: y - 12 };
  }

  let { page, y } = startPage();
  for (const [label, value] of extra) {
    if (y < 75) ({ page, y } = startPage());
    page.drawText(label, { x: 48, y, size: 10, font: bold });
    y -= 17;
    for (const line of wrapText(value, font, 10, 696)) {
      if (y < 48) {
        ({ page, y } = startPage());
        page.drawText(`${label} (continued)`, {
          x: 48,
          y,
          size: 10,
          font: bold,
        });
        y -= 17;
      }
      page.drawText(line, { x: 48, y, size: 10, font });
      y -= 14;
    }
    y -= 14;
  }
}

export async function renderWsgCommentCards(
  cards: CommentCard[],
  template?: Uint8Array,
): Promise<Uint8Array> {
  const form = await PDFDocument.load(template ?? await fetchTemplate());
  const pdf = await PDFDocument.create();
  const [backArt] = await pdf.embedPages([form.getPage(1)]);
  const preferences = pdf.catalog.getOrCreateViewerPreferences();
  preferences.setDuplex(Duplex.DuplexFlipShortEdge);
  preferences.setPrintScaling(PrintScaling.None);
  const font = await pdf.embedFont(StandardFonts.Helvetica);
  const bold = await pdf.embedFont(StandardFonts.HelveticaBold);
  const glyphs = new Set(font.getCharacterSet());
  const printable = (value: string) =>
    Array.from(
      value.normalize("NFC"),
      (c) => /\s/u.test(c) ? " " : glyphs.has(c.codePointAt(0)!) ? c : "?",
    ).join("").trim();
  const cardsPerSheet = 3;
  const overflow: { card: CommentCard; extra: [string, string][] }[] = [];

  for (let index = 0; index < cards.length; index += cardsPerSheet) {
    const front = pdf.addPage([backArt.width, backArt.height]);
    const back = pdf.addPage([backArt.width, backArt.height]);
    back.drawPage(backArt);
    const sheet = cards.slice(index, index + cardsPerSheet);
    for (const [column, card] of sheet.entries()) {
      const extra = drawCard(front, card, column, font, bold, printable);
      if (extra.length) overflow.push({ card, extra });
    }
    for (let unused = sheet.length; unused < cardsPerSheet; unused++) {
      // Short-edge duplex mirrors the card columns across the back.
      back.drawRectangle({
        x: 55 + (cardsPerSheet - 1 - unused) * columnWidth,
        y: 0,
        width: columnWidth,
        height: back.getHeight(),
        color: rgb(1, 1, 1),
      });
    }
  }
  for (const { card, extra } of overflow) {
    drawRegistrationNotes(pdf, card, extra, font, bold, printable);
  }
  return pdf.save();
}
