import {
  Duplex,
  PDFDocument,
  type PDFEmbeddedPage,
  type PDFFont,
  type PDFPage,
  PrintScaling,
  rgb,
  StandardFonts,
} from "npm:pdf-lib@1.17.1";
import { michiganInBloomPdf } from "./assets/michigan-in-bloom.ts";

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
  family: "wool" | "skein" | "garment" | "processedFiber" | "michiganInBloom";
  details: Record<string, string>;
}

export interface CommentCardOptions {
  order?: "category" | "exhibitor";
  category?: string;
  exhibitorNumber?: number;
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
    "wsg_fiber_preparation",
    "How fiber was prepared",
    "Fiber preparation or spinning notes",
  ],
  [
    "techniques",
    "wsg_techniques",
    "Techniques used",
    "Pattern credit or construction notes",
  ],
  ["yarnWeight", "wsg_yarn_weight", "Yarn weight"],
  ["wpi", "wsg_approx_wpi", "Approx. WPI", "Approx WPI"],
  ["yards", "wsg_yards", "Yards"],
  ["pattern", "wsg_pattern_name_and_author", "Name of pattern and author"],
  ["construction", "wsg_construction_techniques", "Construction techniques"],
  ["discipline", "wsg_fiber_discipline", "Fiber Discipline"],
  ["statement", "wsg_artists_statement", "Artist's Statement (no names)"],
  ["otherFiber", "wsg_other_fiber", "Other Fiber"],
  ["alsoEntered", "wsg_also_entered_regular", "Also entered in regular WSG"],
] as const;

function classFamily(className: string): CommentCard["family"] {
  const label = className.trim().toLowerCase();
  if (label === "michigan in bloom") return "michiganInBloom";
  if (label.startsWith("wool ")) return "wool";
  if (label.startsWith("garment ")) return "garment";
  if (label.startsWith("processed fiber ")) return "processedFiber";
  return "skein";
}

const familyOrder: CommentCard["family"][] = [
  "wool",
  "skein",
  "garment",
  "processedFiber",
  "michiganInBloom",
];
const classOrder = new Intl.Collator("en", {
  numeric: true,
  sensitivity: "base",
});

function compareClasses(a: WsgRegistration, b: WsgRegistration): number {
  const left = a.registration_data?.category ?? "";
  const right = b.registration_data?.category ?? "";
  return familyOrder.indexOf(classFamily(left)) -
      familyOrder.indexOf(classFamily(right)) ||
    classOrder.compare(left, right);
}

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
    const ids = [id, ...names.map((name) => labels.get(name.toLowerCase()))];
    for (const answerId of ids) {
      const answer = answerId && answerText(entry.answers?.[answerId]);
      if (!answer) continue;
      details[key] = answer;
      break;
    }
  }
  const title = answerText(data?.project_title);
  if (title) {
    const key = classFamily(data?.category ?? "") === "michiganInBloom"
      ? "entryTitle"
      : "endUse";
    details[key] = title;
  }
  if (typeof data?.wsg_display_allowed === "boolean") {
    details.display = data.wsg_display_allowed ? "Yes" : "No";
  }
  return details;
}

// The registration RPC returns entries in registration order.
export function wsgCommentCards(
  rows: WsgRegistration[],
  offeringId: string,
  options: CommentCardOptions = {},
): CommentCard[] {
  const groups = new Map<string, WsgRegistration[]>();
  for (const row of rows) {
    if (
      row.kind !== "contest" || row.offering_id !== offeringId ||
      row.approval_status !== "accepted" ||
      ["absent", "withdrawn"].includes(row.result?.status ?? "") ||
      (options.category !== undefined &&
        row.registration_data?.category !== options.category) ||
      (options.exhibitorNumber !== undefined &&
        Number(row.exhibitor_number) !== options.exhibitorNumber)
    ) continue;
    const groupKey = JSON.stringify([
      row.exhibitor_id,
      row.registration_data?.category ?? "",
    ]);
    const group = groups.get(groupKey);
    if (group) group.push(row);
    else groups.set(groupKey, [row]);
  }

  return [...groups.values()].sort(([a], [b]) => {
    const exhibitors = a.exhibitor_number - b.exhibitor_number;
    const classes = compareClasses(a, b);
    return options.order === "category"
      ? classes || exhibitors
      : exhibitors || classes;
  }).flatMap((entries) =>
    entries.map((entry, index) => ({
      exhibitorNumber: entry.exhibitor_number,
      entryNumber: index + 1,
      totalEntries: entries.length,
      className: (entry.registration_data?.category ?? "").replace(" · ", "  "),
      family: classFamily(entry.registration_data?.category ?? ""),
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
// Measurements in points from the supplied three-column Michigan in Bloom PDF.
const michiganColumnWidth = 251.834;
const michiganFirstColumn = 18;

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
    const answerSize = 10.5;
    const lines = wrapText(answer, bold, answerSize, answerWidth);
    page.drawText(label, { x: labelX, y, size: labelSize, font, color: ink });
    if (lines.length > rows) {
      extra.push([label, answer]);
      lines.splice(rows - 1, lines.length, "See registration notes");
    }
    for (let row = 0; row < rows; row++) {
      const line = lines[row];
      const baseline = answerY - row * 15;
      if (line) {
        const size = Math.min(
          answerSize,
          answerWidth / bold.widthOfTextAtSize(line, 1),
        );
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

  field("Class name", card.className, 527, { rows: 2 });
  const d = card.details;
  const { family } = card;
  field("Fiber content (breed/color)", d.fiber, 480, { rows: 3 });
  if (
    family === "skein" || family === "garment" || family === "processedFiber"
  ) {
    field("How fiber was prepared:", d.preparation, 410, { rows: 3 });
  }
  if (family === "skein") {
    field("Techniques used:", d.techniques, 340, { rows: 3 });
    field("Intended end use:", d.endUse, 275, { inline: true, rows: 2 });
    field("Approx. WPI:", d.wpi, 230, { width: 94, inline: true });
  } else if (family === "processedFiber") {
    field("Intended end use:", d.endUse, 340, { rows: 3 });
  }
  if (family === "skein" || family === "garment") {
    const yarnY = family === "skein" ? 244 : 340;
    if (d.yarnWeight) {
      field("Yarn weight:", d.yarnWeight, yarnY, { inline: true });
    } else {
      page.drawText("Yarn weight: Fine__  Medium__  Novelty__", {
        x,
        y: yarnY,
        size: 9,
        font,
      });
    }
    field("Yards:", d.yards, family === "skein" ? 230 : 320, {
      offset: family === "skein" ? 102 : 0,
      width: 91,
      inline: true,
    });
  }
  if (family === "garment") {
    page.drawText("(Garments, complete below)", {
      x,
      y: 286,
      size: 10,
      font: bold,
    });
    field("Name of pattern and author:", d.pattern, 269, { rows: 2 });
    field("Construction techniques:", d.construction, 219, { rows: 4 });
  }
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
  if (family !== "processedFiber") {
    field("Display allowed:", d.display, 52, { inline: true });
  }
  return extra;
}

function drawMichiganCard(
  page: PDFPage,
  card: CommentCard,
  column: number,
  bold: PDFFont,
  printable: (value: string) => string,
): [string, string][] {
  const offset = column * michiganColumnWidth;
  const extra: [string, string][] = [];
  const answerSize = 10.5;

  function write(
    label: string,
    value: string | undefined,
    baselines: number[],
    x = 46,
    width = 196,
  ) {
    const answer = printable(value ?? "");
    const lines = wrapText(answer, bold, answerSize, width);
    if (lines.length > baselines.length) {
      extra.push([label, answer]);
      lines.splice(
        baselines.length - 1,
        lines.length,
        "See registration notes",
      );
    }
    for (const [index, line] of lines.entries()) {
      page.drawText(line, {
        x: x + offset,
        y: baselines[index],
        size: answerSize,
        font: bold,
        color: ink,
      });
    }
  }

  function mark(
    value: string | undefined,
    yesX: number,
    noX: number,
    y: number,
  ) {
    if (value !== "Yes" && value !== "No") return;
    const x = (value === "Yes" ? yesX : noX) + offset;
    page.drawLine({
      start: { x, y: y + 2 },
      end: { x: x + 1.7, y },
      thickness: 1,
      color: ink,
    });
    page.drawLine({
      start: { x: x + 1.7, y },
      end: { x: x + 5.5, y: y + 5 },
      thickness: 1,
      color: ink,
    });
  }

  const d = card.details;
  write("Exhibitor #", String(card.exhibitorNumber), [519], 96, 49);
  write("Entry ID", String(card.entryNumber), [519], 193, 49);
  write("Entry title/Description", d.entryTitle, [490]);
  write("Fiber discipline / techniques", d.discipline, [458, 440]);
  write("Angora Percentage Breed and Colors", d.fiber, [408, 394]);
  write("Other fibers / percentages", d.otherFiber, [358, 340]);
  write("Artist’s statement (no names)", d.statement, [
    280,
    262,
    244,
    226,
    208,
    190,
    172,
  ]);
  mark(d.alsoEntered, 183.2, 210.7, 153.8);
  mark(d.display, 158.5, 185.9, 139.8);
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
    page.drawText(label, { x: 48, y, size: 10, font });
    y -= 17;
    for (const line of wrapText(value, bold, 10.5, 696)) {
      if (y < 48) {
        ({ page, y } = startPage());
        page.drawText(`${label} (continued)`, {
          x: 48,
          y,
          size: 10,
          font,
        });
        y -= 17;
      }
      page.drawText(line, { x: 48, y, size: 10.5, font: bold });
      y -= 14;
    }
    y -= 14;
  }
}

export async function renderWsgCommentCards(
  cards: CommentCard[],
  template?: Uint8Array,
): Promise<Uint8Array> {
  const pdf = await PDFDocument.create();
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
  const artwork = new Map<boolean, PDFEmbeddedPage[]>();

  async function loadArtwork(michigan: boolean) {
    const existing = artwork.get(michigan);
    if (existing) return existing;
    const form = await PDFDocument.load(
      michigan
        ? Uint8Array.from(
          atob(michiganInBloomPdf),
          (byte) => byte.charCodeAt(0),
        )
        : template ?? await fetchTemplate(),
    );
    const pages = await pdf.embedPages(
      michigan ? [form.getPage(1), form.getPage(0)] : [form.getPage(1)],
    );
    artwork.set(michigan, pages);
    return pages;
  }

  for (let index = 0; index < cards.length;) {
    const michigan = cards[index].family === "michiganInBloom";
    const sheet: CommentCard[] = [];
    // The two card designs use different widths and must print on separate sheets.
    while (
      sheet.length < cardsPerSheet && index < cards.length &&
      (cards[index].family === "michiganInBloom") === michigan
    ) {
      sheet.push(cards[index++]);
    }
    const [backArt, frontArt] = await loadArtwork(michigan);
    const width = michigan ? michiganColumnWidth : columnWidth;
    const firstColumn = michigan ? michiganFirstColumn : 55;

    function coverColumn(page: PDFPage, column: number) {
      page.drawRectangle({
        x: firstColumn + column * width,
        y: 0,
        width,
        height: page.getHeight(),
        color: rgb(1, 1, 1),
      });
    }

    const front = pdf.addPage([backArt.width, backArt.height]);
    const back = pdf.addPage([backArt.width, backArt.height]);
    if (frontArt) front.drawPage(frontArt);
    back.drawPage(backArt);
    for (const [column, card] of sheet.entries()) {
      const extra = michigan
        ? drawMichiganCard(front, card, column, bold, printable)
        : drawCard(front, card, column, font, bold, printable);
      if (extra.length) overflow.push({ card, extra });
    }
    for (let unused = sheet.length; unused < cardsPerSheet; unused++) {
      if (frontArt) coverColumn(front, unused);
      // Short-edge duplex mirrors the card columns across the back.
      coverColumn(back, cardsPerSheet - 1 - unused);
    }
  }

  for (const { card, extra } of overflow) {
    drawRegistrationNotes(pdf, card, extra, font, bold, printable);
  }
  return pdf.save();
}
