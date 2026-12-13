import { PDFDocument } from "npm:pdf-lib@1.17.1";
import { getDocumentProxy } from "npm:unpdf@1.8.1";
import { renderWsgCommentCards, wsgCommentCards } from "./comment_cards.ts";
import { testCommentCardTemplate } from "./test_template.ts";

Deno.test("numbers accepted WSG entries per exhibitor and class and pairs both print sides", async () => {
  const entry = {
    offering_id: "wsg",
    kind: "contest",
    exhibitor_id: "a",
    exhibitor_number: 700,
    approval_status: "accepted",
    registration_data: { category: "Wool A1 · English spinner’s sample" },
  };
  const second = { ...entry, exhibitor_id: "b", exhibitor_number: 800 };
  const cards = wsgCommentCards([
    entry,
    second,
    {
      ...entry,
      registration_data: { category: "Wool A2 · English whole fleece" },
    },
    entry,
    { ...entry, approval_status: "pending" },
    { ...entry, result: { status: "absent" } },
    { ...entry, result: { status: "withdrawn" } },
    { ...entry, offering_id: "another-contest" },
    { ...second, result: { status: "disqualified" } },
  ], "wsg");
  const expectedCards = [
    {
      exhibitorNumber: 700,
      entryNumber: 1,
      totalEntries: 2,
      className: "Wool A1  English spinner’s sample",
    },
    {
      exhibitorNumber: 700,
      entryNumber: 2,
      totalEntries: 2,
      className: "Wool A1  English spinner’s sample",
    },
    {
      exhibitorNumber: 700,
      entryNumber: 1,
      totalEntries: 1,
      className: "Wool A2  English whole fleece",
    },
    {
      exhibitorNumber: 800,
      entryNumber: 1,
      totalEntries: 2,
      className: "Wool A1  English spinner’s sample",
    },
    {
      exhibitorNumber: 800,
      entryNumber: 2,
      totalEntries: 2,
      className: "Wool A1  English spinner’s sample",
    },
  ];
  if (
    JSON.stringify(cards) !==
      JSON.stringify(expectedCards.map((card) => ({ ...card, details: {} })))
  ) {
    throw new Error(
      "The selected contest's accepted entries were not numbered correctly.",
    );
  }
  const bytes = await renderWsgCommentCards(
    cards,
    await testCommentCardTemplate(),
  );
  const pdf = await PDFDocument.load(bytes);
  if (
    pdf.getPageCount() !== 4 ||
    pdf.getPages().some((page) =>
      page.getWidth() !== 792 || page.getHeight() !== 612
    ) ||
    pdf.catalog.getViewerPreferences()?.getDuplex() !== "DuplexFlipShortEdge"
  ) {
    throw new Error(
      "Expected two landscape Letter sheets set for short-edge duplex printing.",
    );
  }
  const document = await getDocumentProxy(bytes);
  const lastFront = await (await document.getPage(3)).getTextContent();
  const numbers = lastFront.items.flatMap((item) =>
    "str" in item
      ? item.str.trim().split(/\s+/).filter((part) => /^\d+$/.test(part))
      : []
  );
  if (
    numbers.join(" ") !== "800 1 2 800 2 2" ||
    !lastFront.items.some((item) =>
      "str" in item && item.str === "Wool A1 English spinner’s sample"
    )
  ) {
    throw new Error(
      "The final sheet did not print the exhibitor and entry numbers.",
    );
  }
});

Deno.test("fills all WSG comment card fields and prints overflow after the duplex sheets", async () => {
  const notes = `${
    "Handspun yarn with a tight twist. ".repeat(45)
  }END OF NOTES`;
  const [card] = wsgCommentCards([{
    offering_id: "wsg",
    kind: "contest",
    exhibitor_id: "garment",
    exhibitor_number: 710,
    approval_status: "accepted",
    registration_data: {
      category: "Garment A1 · Large wearable, 100% Angora",
      project_title: "Winter wear",
      wsg_display_allowed: false,
    },
    fields: [
      { id: "legacy_fiber", label: "Fiber content and percentages" },
      { id: "legacy_prep", label: "Fiber preparation or spinning notes" },
      {
        id: "legacy_techniques",
        label: "Pattern credit or construction notes",
      },
    ],
    answers: {
      legacy_fiber: "English Angora, white",
      legacy_prep: "Hand combed and carded",
      legacy_techniques: notes,
      wsg_yarn_weight: "Medium",
      wsg_approx_wpi: 12.5,
      wsg_yards: 120,
      wsg_pattern_name_and_author: "Winter Hat by Jane Smith",
      wsg_construction_techniques: "Knit in the round",
      private_note: "DO NOT PRINT",
    },
  }], "wsg");
  const pdf = await getDocumentProxy(
    await renderWsgCommentCards(
      [card],
      await testCommentCardTemplate(),
    ),
  );
  const pageText = async (page: number) =>
    (await (await pdf.getPage(page)).getTextContent()).items.map((item) =>
      "str" in item ? item.str : ""
    ).join(" ").replace(/\s+/g, " ");
  const front = await pageText(1);
  for (
    const value of [
      "Garment A1 Large wearable, 100% Angora",
      "English Angora, white",
      "Hand combed and carded",
      "Winter wear",
      "Medium",
      "12.5",
      "120",
      "Winter Hat by Jane Smith",
      "Knit in the round",
      "Display allowed: No",
      "See registration notes",
    ]
  ) {
    if (!front.includes(value)) {
      throw new Error(`Missing card answer: ${value}`);
    }
  }
  if (
    front.includes("Class#") || front.includes("DO NOT PRINT") ||
    !(await pageText(2)).includes("Back") ||
    !(await pageText(3)).includes("Exhibitor #710") ||
    !(await pageText(pdf.numPages)).includes("END OF NOTES")
  ) {
    throw new Error(
      "Expected a single class field, the judging side, and complete registration notes.",
    );
  }
});
