import {
  PDFDocument,
  type PDFPage,
  rgb,
  StandardFonts,
} from "npm:pdf-lib@1.17.1";

export interface WsgEntry {
  class: string | null;
  exhibitor: string | null;
  exhibitor_number: number | null;
  status: string;
  place: number | null;
  awards: string[];
}

export interface WsgReport {
  show_name: string;
  contest_name: string;
  host_club: string | null;
  location: string | null;
  start_date: string;
  end_date: string;
  published_at: string | null;
  sanction_status: string;
  due_date: string;
  configured_classes: string[];
  entries: WsgEntry[];
}

const overallAwards = [
  "Best Wool",
  "Best Skein",
  "Best Garment",
  "Best in Show",
  "Judge’s Choice",
];

export function groupWsgClasses(report: WsgReport) {
  const classes = new Map<string, WsgEntry[]>(
    report.configured_classes.map((name) => [name, []]),
  );
  for (const entry of report.entries) {
    const name = entry.class || "Unassigned class";
    if (!classes.has(name)) classes.set(name, []);
    classes.get(name)!.push(entry);
  }
  return [...classes].map(([name, entries]) => ({
    name,
    count: entries.length,
    placings: entries.filter((entry) =>
      entry.place !== null && entry.place >= 1 && entry.place <= 10 &&
      entry.status !== "disqualified"
    ).sort((left, right) => left.place! - right.place!),
  }));
}

// Coordinates are in points from the top of the September 2025 NARBC form.
// The checksum protects the overlays if NARBC replaces the file at this URL.
export const narbcHostReportUrl =
  "https://nationalangorarabbitbreeders.com/assets/images/NARBC-WSG-Show-Report-9-25.pdf";
const templateChecksum =
  "2fcae57aa648a28edeee40249641a86f8530e54689158f07acc415fa328fd2af";
let officialTemplate: Promise<Uint8Array> | undefined;

async function fetchOfficialTemplate(): Promise<Uint8Array> {
  const response = await fetch(narbcHostReportUrl, {
    redirect: "error",
    signal: AbortSignal.timeout(12000),
  });
  if (!response.ok) {
    throw new Error("The official NARBC Host Report is unavailable.");
  }
  const bytes = new Uint8Array(await response.arrayBuffer());
  const checksum = Array.from(
    new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)),
    (byte) => byte.toString(16).padStart(2, "0"),
  ).join("");
  if (checksum !== templateChecksum) {
    throw new Error(
      "The NARBC form has changed. Verify its layout before filling it.",
    );
  }
  return bytes;
}

function loadOfficialTemplate(): Promise<Uint8Array> {
  return officialTemplate ??= fetchOfficialTemplate().catch((error) => {
    officialTemplate = undefined;
    throw error;
  });
}

const officialRows = [
  {
    page: 0,
    countY: 97.24,
    firstY: 120.49,
    codes: ["Wool A1", "Wool A2", "Wool B1"],
    countX: [89.4, 269.4, 451.9],
  },
  {
    page: 0,
    countY: 441.52,
    firstY: 464.76,
    codes: ["Wool B2", "Wool C1", "Wool C2"],
    countX: [89.4, 276.8, 454.4],
  },
  {
    page: 1,
    countY: 69.17,
    firstY: 92.41,
    codes: ["Wool D1", "Wool D2", "Processed Fiber A"],
    countX: [89.4, 269.4, 451.9],
  },
  {
    page: 1,
    countY: 435.94,
    firstY: 459.18,
    codes: ["Processed Fiber B"],
    countX: [89.4],
  },
  {
    page: 2,
    countY: 98.31,
    firstY: 121.55,
    codes: ["Skein A1", "Skein A2", "Skein A3"],
    countX: [94.4, 276.8, 451.9],
  },
  {
    page: 2,
    countY: 442.58,
    firstY: 465.83,
    codes: ["Skein B1", "Skein B2", "Skein B3"],
    countX: [99.3, 278.1, 449.4],
  },
  {
    page: 3,
    countY: 69.17,
    firstY: 92.41,
    codes: ["Skein C1", "Skein C2", "Skein C3"],
    countX: [104.3, 289.3, 471.7],
  },
  {
    page: 3,
    countY: 412.13,
    firstY: 435.37,
    codes: ["Skein D1", "Skein D2", "Skein D3"],
    countX: [106.8, 276.8, 454.4],
  },
  {
    page: 4,
    countY: 114.15,
    firstY: 137.39,
    codes: ["Skein E"],
    countX: [106.8],
  },
  {
    page: 5,
    countY: 92.98,
    firstY: 116.22,
    codes: ["Garment A1", "Garment A2", "Garment B1"],
    countX: [101.8, 284.3, 464.3],
  },
  {
    page: 5,
    countY: 437.25,
    firstY: 460.49,
    codes: ["Garment B2", "Garment C", "Garment D"],
    countX: [89.4, 275.6, 466.8],
  },
  {
    page: 6,
    countY: 69.17,
    firstY: 92.41,
    codes: ["Garment E1", "Garment E2", "Garment F1"],
    countX: [104.3, 284.3, 461.8],
  },
  {
    page: 6,
    countY: 435.94,
    firstY: 459.18,
    codes: ["Garment F2", "Garment G"],
    countX: [104.3, 279.3],
  },
];

export function officialWsgCode(className: string): string | undefined {
  const match = className.trim().match(
    /^(Wool|Skein|Garment|Processed Fiber)\s+([A-G][1-3]?)(?=$|[\s.·:–—-])/i,
  );
  if (!match) return undefined;
  const family = match[1].toLowerCase() === "processed fiber"
    ? "Processed Fiber"
    : match[1][0].toUpperCase() + match[1].slice(1).toLowerCase();
  const code = `${family} ${match[2].toUpperCase()}`;
  return code === "Garment D1" || code === "Garment D2" ? "Garment D" : code;
}

const exhibitor = (entry: WsgEntry) =>
  entry.exhibitor || `Exhibitor ${entry.exhibitor_number ?? "unavailable"}`;

export async function renderWsgReport(
  report: WsgReport,
  template?: Uint8Array,
): Promise<Uint8Array> {
  const pdf = await PDFDocument.load(template ?? await loadOfficialTemplate(), {
    updateMetadata: false,
  });
  const pages = pdf.getPages();
  if (
    pages.length !== 9 ||
    pages.some((page) =>
      page.getWidth() !== 612 || page.getHeight() !== 792 ||
      page.getRotation().angle !== 0
    )
  ) throw new Error("Unexpected NARBC Host Report page layout.");

  const date = new Date(report.published_at || `${report.end_date}T00:00:00Z`);
  pdf.setCreationDate(date);
  pdf.setModificationDate(date);
  const typeface = await pdf.embedFont(StandardFonts.Helvetica);
  const bold = await pdf.embedFont(StandardFonts.HelveticaBold);
  const ink = rgb(0.06, 0.15, 0.29);
  const supported = new Set(typeface.getCharacterSet());
  const printable = (value: string) =>
    [...value.replace(/\s+/g, " ")]
      .map((char) =>
        supported.has(char.codePointAt(0)!)
          ? char
          : [...char.normalize("NFKD")].find((part) =>
            supported.has(part.codePointAt(0)!)
          ) ?? "?"
      )
      .join("");

  function put(
    page: PDFPage,
    text: string,
    x: number,
    top: number,
    width: number,
    maxSize = 10,
    heading = false,
  ): boolean {
    const font = heading ? bold : typeface;
    let value = printable(text);
    const size = Math.max(
      7,
      Math.min(maxSize, width / Math.max(font.widthOfTextAtSize(value, 1), 1)),
    );
    const overflow = font.widthOfTextAtSize(value, size) > width;
    if (overflow) {
      while (font.widthOfTextAtSize(value + "…", size) > width) {
        value = value.slice(0, -1);
      }
      value += "…";
    }
    page.drawText(value, {
      x,
      y: page.getHeight() - top,
      size,
      font,
      color: ink,
    });
    return overflow;
  }

  for (const page of pages) {
    if (!report.published_at) {
      put(
        page,
        "DRAFT — Results have not been published",
        36,
        25,
        540,
        9,
        true,
      );
    }
  }

  const classes = groupWsgClasses(report);
  const printed = new Set<string>();
  const supplement = new Set<string>();
  for (const row of officialRows) {
    const page = pages[row.page];
    for (const [column, code] of row.codes.entries()) {
      const matches = classes.filter((group) =>
        officialWsgCode(group.name) === code
      );
      const count = matches.reduce((sum, group) => sum + group.count, 0);
      put(page, String(count), row.countX[column] + 3, row.countY - 1, 58);
      if (matches.length > 1) {
        put(
          page,
          "See continuation",
          63 + 180 * column,
          row.firstY - 12,
          145,
          8,
          true,
        );
        continue;
      }
      const group = matches[0];
      if (!group) continue;
      printed.add(group.name);
      for (let place = 1; place <= 10; place++) {
        const names = group.placings.filter((entry) => entry.place === place)
          .map(exhibitor);
        if (
          names.length &&
          put(
            page,
            names.join("; "),
            63 + 180 * column,
            row.firstY + 27.605 * (place - 1),
            148,
          )
        ) {
          supplement.add(group.name);
        }
      }
    }
  }

  const awardRows = [
    {
      top: 124.4,
      nameX: 165,
      classX: 143,
      headerPage: 0,
      headerX: 230,
      headerWidth: 184,
    },
    {
      top: 263.37,
      nameX: 165,
      classX: 143,
      headerPage: 2,
      headerX: 231,
      headerWidth: 255,
    },
    {
      top: 402.34,
      nameX: 186,
      classX: 164,
      headerPage: 5,
      headerX: 266,
      headerWidth: 220,
    },
    { top: 541.3, nameX: 181, classX: 158 },
    { top: 680.27, nameX: 187, classX: 168 },
  ];
  const overflowAwards: string[] = [];
  for (const [index, award] of overallAwards.entries()) {
    const winners = report.entries.filter((entry) =>
      entry.status !== "disqualified" && entry.awards.includes(award)
    );
    if (!winners.length) continue;
    const row = awardRows[index];
    const names = winners.map(exhibitor).join("; ");
    const categories = winners.map((entry) => entry.class || "Unassigned class")
      .join("; ");
    const nameOverflow = put(
      pages[7],
      names,
      row.nameX,
      row.top,
      475 - row.nameX,
    );
    const classOverflow = put(
      pages[7],
      categories,
      row.classX,
      row.top + 34.93,
      475 - row.classX,
    );
    if (nameOverflow || classOverflow) {
      overflowAwards.push(`${award} — ${names} / ${categories}`);
    }
    if (row.headerPage !== undefined) {
      const winnerSummary = winners.map((entry) =>
        `${
          officialWsgCode(entry.class ?? "") || entry.class ||
          "Unassigned class"
        } / ${exhibitor(entry)}`
      ).join("; ");
      put(
        pages[row.headerPage],
        winnerSummary,
        row.headerX!,
        46,
        row.headerWidth!,
        9,
      );
    }
  }

  // The official ninth page is blank. Use it for show identification and
  // preserve separately placed classes that do not have their own form line.
  let page = pages[8];
  let top = 45;
  function line(value: string, heading = false, size = 10) {
    let remaining = printable(value);
    while (remaining.length) {
      if (top > 745) {
        page = pdf.addPage([612, 792]);
        top = 45;
        put(page, "WSG Host Report continuation", 36, top, 540, 12, true);
        top += 20;
      }
      const font = heading ? bold : typeface;
      let end = remaining.length;
      while (font.widthOfTextAtSize(remaining.slice(0, end), size) > 540) end--;
      if (end < remaining.length) {
        const space = remaining.lastIndexOf(" ", end);
        if (space > 0) end = space;
      }
      put(page, remaining.slice(0, end), 36, top, 540, size, heading);
      remaining = remaining.slice(end).trimStart();
      top += size + 5;
    }
  }
  line("WSG Host Report — Show details and continuation", true, 14);
  line(report.show_name, true, 12);
  if (report.contest_name !== report.show_name) line(report.contest_name);
  line([report.host_club, report.location].filter(Boolean).join(" / "));
  line(
    `Show dates  ${report.start_date}${
      report.end_date === report.start_date ? "" : ` to ${report.end_date}`
    }`,
  );
  line(`Sanction status  ${report.sanction_status}`);
  line(`Report due  ${report.due_date}`);
  line(
    "Skein results follow the current contest class codes. The form uses earlier class labels.",
  );
  if (overflowAwards.length) {
    top += 8;
    line("Overall award details", true);
    for (const award of overflowAwards) line(award);
  }
  const continuing = classes.filter((group) =>
    !printed.has(group.name) || supplement.has(group.name)
  );
  if (continuing.length) {
    put(
      pages[0],
      "See page 9 for show details and additional class results.",
      36,
      765,
      540,
      9,
    );
    top += 8;
    line("Additional class results", true, 12);
    for (const group of continuing) {
      if (top > 715) top = 746;
      line(
        `${group.name} — ${group.count} ${
          group.count === 1 ? "entry" : "entries"
        }`,
        true,
      );
      for (const entry of group.placings) {
        line(`${entry.place}. ${exhibitor(entry)}`);
      }
      top += 4;
    }
  }
  return pdf.save();
}
