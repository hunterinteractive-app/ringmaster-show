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
      classCode: "Wool A1",
    },
    {
      exhibitorNumber: 700,
      entryNumber: 2,
      totalEntries: 2,
      classCode: "Wool A1",
    },
    {
      exhibitorNumber: 700,
      entryNumber: 1,
      totalEntries: 1,
      classCode: "Wool A2",
    },
    {
      exhibitorNumber: 800,
      entryNumber: 1,
      totalEntries: 2,
      classCode: "Wool A1",
    },
    {
      exhibitorNumber: 800,
      entryNumber: 2,
      totalEntries: 2,
      classCode: "Wool A1",
    },
  ];
  if (JSON.stringify(cards) !== JSON.stringify(expectedCards)) {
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
    !lastFront.items.some((item) => "str" in item && item.str === "Wool A1")
  ) {
    throw new Error(
      "The final sheet did not print the exhibitor and entry numbers.",
    );
  }
});
