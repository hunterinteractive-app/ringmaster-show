import { getDocumentProxy } from "npm:unpdf@1.8.1";
import {
  groupWsgClasses,
  officialWsgCode,
  renderWsgReport,
  type WsgReport,
} from "./pdf.ts";
import { testTemplate } from "./test_template.ts";

export const sampleReport: WsgReport = {
  show_name: "Synthetic Show",
  contest_name: "Wool, Skein & Garment",
  host_club: "Test Club",
  location: "Test Hall",
  start_date: "2026-12-01",
  end_date: "2026-12-02",
  published_at: "2026-12-02T16:00:00Z",
  sanction_status: "sanctioned",
  due_date: "2027-01-01",
  configured_classes: [
    "Wool A1",
    "Skein E",
    "Garment D1 · Cottage, entrant-raised",
    "Garment D2 · Cottage, other source",
    "Garment F2 · Felted small",
    "Processed Fiber A · Blended batt",
    "Processed Fiber C · Art batt",
  ],
  entries: [
    {
      class: "Wool A1",
      exhibitor: "José Artist",
      exhibitor_number: 11,
      status: "recorded",
      place: 10,
      awards: ["Best Wool"],
    },
    {
      class: "Wool A1",
      exhibitor: "Disqualified Artist",
      exhibitor_number: 12,
      status: "disqualified",
      place: null,
      awards: [],
    },
    {
      class: "Garment D1 · Cottage, entrant-raised",
      exhibitor: "Cottage One",
      exhibitor_number: 21,
      status: "recorded",
      place: 1,
      awards: [],
    },
    {
      class: "Garment D2 · Cottage, other source",
      exhibitor: "Cottage Two",
      exhibitor_number: 22,
      status: "recorded",
      place: 1,
      awards: [],
    },
    {
      class: "Garment F2 · Felted small",
      exhibitor: "Small Garment",
      exhibitor_number: 23,
      status: "recorded",
      place: 2,
      awards: [],
    },
    {
      class: "Processed Fiber A · Blended batt",
      exhibitor: "Blended Test",
      exhibitor_number: 24,
      status: "recorded",
      place: 1,
      awards: [],
    },
    {
      class: "Processed Fiber C · Art batt",
      exhibitor: "Art Batt Test",
      exhibitor_number: 25,
      status: "recorded",
      place: 3,
      awards: [],
    },
  ],
};

Deno.test("fills the source pages and keeps classes without their own line on a continuation", async () => {
  const [wool, skein] = groupWsgClasses(sampleReport);
  if (wool.count !== 2 || wool.placings.length !== 1 || skein.count !== 0) {
    throw new Error("Class counts or placings do not match the report.");
  }
  if (officialWsgCode("Skein A10 · Custom") !== undefined) {
    throw new Error("Custom class code should not fill a standard line.");
  }

  const template = await testTemplate();
  const bytes = await renderWsgReport(sampleReport, template);
  const retry = await renderWsgReport(sampleReport, template);
  if (
    bytes.length !== retry.length || bytes.some((byte, i) => byte !== retry[i])
  ) {
    throw new Error("A delivery retry must use the same PDF bytes.");
  }
  const pdf = await getDocumentProxy(bytes);
  try {
    const readPage = async (pageNumber: number) => {
      const page = await pdf.getPage(pageNumber);
      const result = await page.getTextContent();
      return result.items.map((item) => "str" in item ? item.str : "").join(
        " ",
      );
    };
    const first = await readPage(1);
    if (
      !first.includes("Original form page 1") ||
      !first.includes("José Artist") ||
      !first.includes("2") || first.includes("Disqualified Artist")
    ) {
      throw new Error(
        "Wool winner or count missing from the official first page.",
      );
    }
    if (
      !(await readPage(2)).includes("Blended Test") ||
      !(await readPage(7)).includes("Small Garment")
    ) {
      throw new Error(
        "A class whose printed code differs was assigned to the wrong slot.",
      );
    }
    if (!(await readPage(6)).includes("See continuation")) {
      throw new Error(
        "The shared Cottage slot must point to the separate results.",
      );
    }
    const winners = await readPage(8);
    if (!winners.includes("José Artist") || !winners.includes("Wool A1")) {
      throw new Error("Overall winner or its class is missing.");
    }
    const appendix = await readPage(9);
    for (
      const expected of [
        "Cottage One",
        "Cottage Two",
        "Art Batt Test",
        "Report due 2027-01-01",
      ]
    ) {
      if (!appendix.includes(expected)) {
        throw new Error(`Continuation missing: ${expected}`);
      }
    }
  } finally {
    await pdf.loadingTask.destroy();
  }
});
