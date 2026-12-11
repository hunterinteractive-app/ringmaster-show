// @deno-types="npm:@types/pdfkit@0.13.8"
import PDFDocument from "npm:pdfkit@0.15.0";
import { Buffer } from "node:buffer";
import { waveSheetNote } from "./helpers.ts";

export function safe(row: Record<string, unknown>, key: string): string {
  return (row[key] ?? "").toString().trim();
}

export function money(value: unknown): string {
  const n = typeof value === "number" ? value : Number(value);
  if (!Number.isFinite(n)) return "$—";
  return `$${n.toFixed(2)}`;
}

export function exhibitorName(entry: Record<string, unknown>): string {
  return safe(entry, "exhibitor_label") || "(Unknown Exhibitor)";
}

function isFurEntry(row: Record<string, unknown>): boolean {
  return safe(row, "is_fur").toLowerCase() === "true" ||
    /\b(?:fur|wool)\b/i.test(safe(row, "class_name"));
}

function groupVarietyLabel(row: Record<string, unknown>): string {
  const furVariety = isFurEntry(row) && safe(row, "fur_variety");
  if (furVariety) return furVariety;
  const groupName = safe(row, "group_name");
  const variety = safe(row, "variety");

  if (groupName && variety) return `${groupName} / ${variety}`;
  if (groupName) return groupName;
  return variety;
}

function entrySectionLabel(row: Record<string, unknown>): string {
  const kind = safe(row, "section_kind");
  return safe(row, "section_display_name") ||
    [kind.charAt(0).toUpperCase() + kind.slice(1), safe(row, "section_letter")]
      .filter(Boolean).join(" ");
}

function sectionKey(row: Record<string, unknown>): string {
  return safe(row, "section_id") || entrySectionLabel(row);
}

function sectionKindRank(row: Record<string, unknown>): number {
  const kind = safe(row, "section_kind").toLowerCase();
  if (kind === "open") return 0;
  if (kind === "youth") return 1;
  return 2;
}

function animalSectionKey(row: Record<string, unknown>): string {
  const animalId = safe(row, "animal_id");
  const sectionId = safe(row, "section_id");
  return animalId && sectionId ? `${animalId}|${sectionId}` : "";
}

const compareNames = new Intl.Collator("en", { sensitivity: "base" }).compare;

function sexRank(sex: string): number {
  const label = sex.toLowerCase();
  if (/^(b|bucks?|boars?|m|male)$/.test(label)) return 0;
  if (/^(d|does?|sows?|f|female)$/.test(label)) return 1;
  return 2;
}

export function displayAgeClassOnly(raw: string): string {
  const lower = raw.toLowerCase();
  if (lower.includes("senior")) return "Senior";
  if (lower.includes("intermediate")) return "Intermediate";
  if (lower.includes("junior")) return "Junior";
  return raw;
}

export function drawText(
  doc: { text(text: string, options: object): unknown },
  text: string,
  options = {},
) {
  doc.text(text || "", options);
}

export function buildPdfBytes({
  show,
  sectionLabel,
  entries,
  wave,
}: {
  show: Record<string, unknown>;
  sectionLabel: string;
  entries: Record<string, unknown>[];
  wave?: Record<string, unknown>;
}): Promise<Uint8Array> {
  return new Promise((resolve, reject) => {
    const doc = new PDFDocument({
      size: "LETTER",
      margin: 28,
      bufferPages: true,
    });

    const chunks: Uint8Array[] = [];

    doc.on("data", (chunk: Uint8Array) => chunks.push(chunk));
    doc.on("end", () => resolve(Buffer.concat(chunks)));
    doc.on("error", reject);

    const entriesByAnimalAndSection = new Map<
      string,
      { regular: typeof entries; fur: typeof entries }
    >();
    for (const entry of entries) {
      const key = animalSectionKey(entry);
      if (!key) continue;
      const group = entriesByAnimalAndSection.get(key) ??
        { regular: [], fur: [] };
      (isFurEntry(entry) ? group.fur : group.regular).push(entry);
      entriesByAnimalAndSection.set(key, group);
    }

    const displayRows = entries.flatMap((entry) => {
      const fur = isFurEntry(entry);
      const group = entriesByAnimalAndSection.get(animalSectionKey(entry));
      const regular = group?.regular.length === 1
        ? group.regular[0]
        : undefined;
      const pairedFur = regular && group?.fur.length === 1
        ? group.fur[0]
        : undefined;
      if (fur && pairedFur) return [];

      const furEntry = fur ? entry : pairedFur;
      const sex = safe(entry, "sex") ||
        (fur && regular ? safe(regular, "sex") : "") ||
        (furEntry ? safe(furEntry, "sex") || safe(furEntry, "animal_sex") : "");
      const variety = safe(entry, "variety");
      const furVariety = fur ? safe(entry, "fur_variety") : "";
      const varietyLabel = groupVarietyLabel(entry);
      const pairedVariety = pairedFur
        ? safe(pairedFur, "fur_variety") || safe(pairedFur, "variety")
        : "";
      const showPairedVariety = pairedVariety &&
        compareNames(pairedVariety, variety) !== 0 &&
        compareNames(pairedVariety, varietyLabel) !== 0;

      return [{
        entry,
        fur,
        markedFur: Boolean(furEntry),
        sex,
        groupName: furVariety ? "" : safe(entry, "group_name"),
        groupOrder: furVariety ? 9999 : Number(entry.group_sort_order ?? 9999),
        variety: furVariety || variety,
        varietyOrder: furVariety && compareNames(furVariety, variety) !== 0
          ? 9999
          : Number(entry.variety_sort_order ?? 9999),
        varietyLabel: showPairedVariety
          ? `${varietyLabel} (Fur/Wool: ${pairedVariety})`.trim()
          : varietyLabel,
      }];
    }).sort((a, b) =>
      sectionKindRank(a.entry) - sectionKindRank(b.entry) ||
      Number(a.entry.section_sort_order ?? 9999) -
        Number(b.entry.section_sort_order ?? 9999) ||
      compareNames(
        safe(a.entry, "section_letter"),
        safe(b.entry, "section_letter"),
      ) ||
      sectionKey(a.entry).localeCompare(sectionKey(b.entry)) ||
      compareNames(safe(a.entry, "breed"), safe(b.entry, "breed")) ||
      a.groupOrder - b.groupOrder || compareNames(a.groupName, b.groupName) ||
      a.varietyOrder - b.varietyOrder || compareNames(a.variety, b.variety) ||
      sexRank(a.sex) - sexRank(b.sex) ||
      compareNames(safe(a.entry, "tattoo"), safe(b.entry, "tattoo"))
    );

    const first = displayRows[0]?.entry ?? {};
    const name = exhibitorName(first);
    const exhibitorNumber = safe(first, "exhibitor_number");
    const exhibitorLabel = exhibitorNumber
      ? `${name}    Exhibitor #: ${exhibitorNumber}`
      : name;
    const allShows = money(first["balance_due_all_shows"]);
    const thisShow = money(first["balance_due_this_show"]);

    doc.fontSize(14).font("Helvetica-Bold").text(
      safe(show, "name") || "RingMaster Show",
      { align: "center" },
    );

    doc.moveDown(0.2);
    doc.fontSize(11).font("Helvetica").text(sectionLabel, { align: "center" });
    doc.moveDown(0.2);
    doc.fontSize(12).font("Helvetica-Bold").text("Exhibitor Check-In Sheet", {
      align: "center",
    });

    doc.moveDown();

    doc.fontSize(11).font("Helvetica-Bold").text("Balance Due", {
      align: "right",
      underline: true,
    });
    doc.fontSize(10).text(`All Shows: ${allShows}`, { align: "right" });
    doc.text(`This Show: ${thisShow}`, { align: "right" });

    doc.moveDown();

    // Keep the normal emailed sheet's name/count bar. Allow a long name and
    // exhibitor number to wrap without clipping or overlapping the entry count.
    const exhibitorY = doc.y;
    const barWidth = 556;
    doc.fontSize(11).font("Helvetica-Bold");
    const barHeight = Math.max(
      24,
      doc.heightOfString(exhibitorLabel, { width: 330 }) + 12,
    );
    doc.rect(28, exhibitorY, barWidth, barHeight)
      .fillAndStroke("#e5e5e5", "#000000");
    doc.fillColor("#000000");
    doc.text(exhibitorLabel, 38, exhibitorY + 6, { width: 330 });
    doc.text(`Number Entered  ${entries.length}`, 380, exhibitorY + 6, {
      width: barWidth - 362,
    });
    doc.x = 28;
    doc.y = exhibitorY + barHeight + 8;

    const addressLines = [
      safe(first, "address_line1"),
      safe(first, "address_line2"),
      `${safe(first, "city")}${
        safe(first, "city") && safe(first, "state") ? ", " : ""
      }${safe(first, "state")} ${safe(first, "zip")}`.trim(),
      safe(first, "phone") ? `Phone: ${safe(first, "phone")}` : "",
      safe(first, "email") ? `Email: ${safe(first, "email")}` : "",
    ].filter(Boolean);

    doc.fontSize(9).font("Helvetica");
    for (const line of addressLines) drawText(doc, line);

    doc.moveDown();

    doc.font("Helvetica-Bold").text("Show Secretary:");
    doc.font("Helvetica");
    drawText(doc, safe(show, "secretary_name") || "(Not set)");
    drawText(doc, safe(show, "secretary_phone"));
    drawText(doc, safe(show, "secretary_email"));

    doc.moveDown();

    doc.fontSize(9);
    doc.text(
      "» If there are any problems with your entry as shown below please reach out to the show secretary.",
    );
    doc.text(
      "» No corrections or changes can be made at the judging table or after the show starts.",
    );
    doc.text(
      "» A ? in any column indicates the correct information is not known.",
    );

    if (wave) {
      doc.moveDown(0.5);
      const zone = safe(show, "timezone") || "America/Indiana/Indianapolis";
      const format = (v: unknown) =>
        new Date(String(v)).toLocaleString("en-US", {
          timeZone: zone,
          dateStyle: "medium",
          timeStyle: "short",
        });
      doc.text(
        `Check-in: ${format(wave.checkin_starts_at)} to ${
          format(wave.checkin_ends_at)
        } (${zone})`,
      );
      doc.text(
        `Show date: ${wave.show_date} • Check-out: ${wave.checkout_date}`,
      );
      doc.moveDown(0.4);
      doc.text(waveSheetNote);
    }
    doc.moveDown();

    const startX = 28;
    let y = doc.y;
    const cols = [
      { label: "Ear #", width: 85 },
      { label: "Coop #", width: 50 },
      { label: "Breed", width: 117 },
      { label: "Group / Variety", width: 148 },
      { label: "Class", width: 70 },
      { label: "Sex", width: 51 },
      { label: "Fur", width: 35 },
    ];
    const columnLabels = cols.map((c) => c.label);
    const headingRowHeight = 22;
    const entryRowHeight = 26;
    const tableBottom = 740;

    function row(values: string[], header = false) {
      let x = startX;
      const rowHeight = header ? headingRowHeight : entryRowHeight;

      for (let i = 0; i < cols.length; i++) {
        doc
          .rect(x, y, cols[i].width, rowHeight)
          .fillAndStroke(header ? "#e5e5e5" : "#ffffff", "#000000");

        doc.fillColor("#000000");
        doc.fontSize(8).font(header ? "Helvetica-Bold" : "Helvetica");
        doc.text(values[i] ?? "", x + 3, y + 6, {
          width: cols[i].width - 6,
          height: rowHeight - 6,
        });

        x += cols[i].width;
      }

      y += rowHeight;
    }

    function startSection(label: string) {
      const labelWidth = barWidth - 12;
      doc.fontSize(10).font("Helvetica-Bold");
      const labelHeight = label
        ? Math.max(20, doc.heightOfString(label, { width: labelWidth }) + 9)
        : 0;
      if (y + labelHeight + headingRowHeight + entryRowHeight > tableBottom) {
        doc.addPage();
        y = 28;
      }
      if (label) {
        doc.rect(startX, y, barWidth, labelHeight)
          .fillAndStroke("#d8dfe6", "#000000");
        doc.fillColor("#000000").text(label, startX + 6, y + 5, {
          width: labelWidth,
        });
        y += labelHeight;
      }
      row(columnLabels, true);
    }

    let activeSection: string | undefined;
    for (const { entry: e, fur, markedFur, sex, varietyLabel } of displayRows) {
      const section = sectionKey(e);
      if (section !== activeSection) {
        if (activeSection !== undefined) y += 6;
        startSection(entrySectionLabel(e));
        activeSection = section;
      } else if (y + entryRowHeight > tableBottom) {
        startSection(entrySectionLabel(e));
      }

      row([
        safe(e, "animal_name") || safe(e, "tattoo"),
        safe(e, "coop_number"),
        safe(e, "breed"),
        varietyLabel,
        fur ? "Fur / Wool" : displayAgeClassOnly(safe(e, "class_name")),
        sex,
        markedFur ? "X" : "",
      ]);
    }

    if (wave) {
      const pages = doc.bufferedPageRange();
      for (let i = pages.start; i < pages.start + pages.count; i++) {
        doc.switchToPage(i);
        doc.fontSize(9).font("Helvetica").text(
          `RingMaster Show • ${sectionLabel} • Page ${i + 1} of ${pages.count}`,
          28,
          750,
          { lineBreak: false },
        );
      }
    } else {
      doc.moveDown();
      doc.fontSize(9).text("RingMaster Show", 28, 760, { lineBreak: false });
    }
    doc.end();
  });
}
