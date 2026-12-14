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
      JSON.stringify(
        expectedCards.map((card) => ({ ...card, family: "wool", details: {} })),
      )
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

Deno.test("prints the selected class questions in bold and includes long answers after the duplex sheets", async () => {
  const notes = `${
    "Handspun yarn with a tight twist. ".repeat(45)
  }END OF NOTES`;
  const entry = {
    offering_id: "wsg",
    kind: "contest",
    exhibitor_id: "artist",
    exhibitor_number: 710,
    approval_status: "accepted",
    registration_data: {
      category: "Skein A1 · Fine, 100% Angora",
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
      wsg_fiber_discipline: "Needle felting",
      wsg_artists_statement: "A study of spring colors",
      wsg_other_fiber: "Silk",
      wsg_also_entered_regular: "Yes",
      private_note: "DO NOT PRINT",
    },
  };
  const cases = [
    {
      category: entry.registration_data.category,
      includes: [
        "Hand combed and carded",
        "Winter wear",
        "Medium",
        "12.5",
        "120",
        "Display allowed: No",
        "See registration notes",
      ],
      excludes: ["Construction techniques", "Fiber Discipline"],
    },
    {
      category: "Wool A1 · English spinner’s sample",
      includes: ["Display allowed: No"],
      excludes: [
        "Intended end use",
        "Winter wear",
        "How fiber was prepared",
        "Techniques used",
        "Yarn weight",
        "Approx. WPI",
        "Yards",
        "Construction techniques",
      ],
    },
    {
      category: "Garment A1 · Large wearable, 100% Angora",
      includes: [
        "Hand combed and carded",
        "Medium",
        "120",
        "Winter Hat by Jane Smith",
        "Knit in the round",
        "Display allowed: No",
      ],
      excludes: [
        "Intended end use",
        "Approx. WPI",
        "Techniques used",
        "See registration notes",
      ],
    },
    {
      category: "Processed Fiber A · Blended batt",
      includes: [
        "Winter wear",
        "Hand combed and carded",
        "Display allowed: No",
      ],
      excludes: [
        "Yarn weight",
        "Techniques used",
        "Approx. WPI",
        "Yards",
        "Construction techniques",
      ],
    },
    {
      category: "Michigan in Bloom",
      includes: [
        "Michigan in Bloom",
        "Winter wear",
        "Needle felting",
        "A study of spring colors",
        "Silk",
        "Also entered in regular WSG?",
        "OK TO DISPLAY?",
      ],
      excludes: [
        "Intended end use",
        "How fiber was prepared",
        "Techniques used",
        "Yarn weight",
        "Approx. WPI",
        "Yards",
        "Construction techniques",
      ],
    },
  ];
  const template = await testCommentCardTemplate();
  for (const { category, includes, excludes } of cases) {
    const cards = wsgCommentCards([{
      ...entry,
      registration_data: { ...entry.registration_data, category },
    }], "wsg");
    const pdf = await getDocumentProxy(
      await renderWsgCommentCards(
        cards,
        template,
      ),
    );
    const pageText = async (page: number) =>
      (await (await pdf.getPage(page)).getTextContent()).items.map((item) =>
        "str" in item ? item.str : ""
      ).join(" ").replace(/\s+/g, " ");
    const front = await pageText(1);
    const isMichigan = category === "Michigan in Bloom";
    for (const value of ["English Angora, white", ...includes]) {
      if (!front.includes(value)) {
        throw new Error(`${category} is missing card answer: ${value}`);
      }
    }
    if (
      ["Class#", "DO NOT PRINT", ...excludes].some((value) =>
        front.includes(value)
      ) ||
      !(await pageText(2)).includes(
        isMichigan ? "Interpretation of theme" : "Back",
      ) ||
      (category === entry.registration_data.category &&
        (!(await pageText(3)).includes("Exhibitor #710") ||
          !(await pageText(pdf.numPages)).includes("END OF NOTES")))
    ) {
      throw new Error(
        `Unexpected questions, missing judging side or incomplete notes for ${category}.`,
      );
    }
    const frontPage = await pdf.getPage(1);
    await frontPage.getOperatorList();
    const textItems = (await frontPage.getTextContent()).items;
    const answer = textItems.find((item) =>
      "str" in item && item.str === "English Angora, white"
    );
    const label = textItems.find((item) =>
      "str" in item &&
      (isMichigan
        ? item.str.includes("Angora Percentage Breed")
        : item.str === "Fiber content (breed/color)")
    );
    if (
      !answer || !("fontName" in answer) || !label || !("fontName" in label) ||
      !frontPage.commonObjs.get(answer.fontName).name.includes("Bold") ||
      frontPage.commonObjs.get(label.fontName).name.includes("Bold")
    ) {
      throw new Error(
        "Expected the typed answer to use the bold font and the prompt to use the regular font.",
      );
    }
  }
});

Deno.test("sorts and filters comment cards by category or numeric exhibitor number", async () => {
  const base = {
    offering_id: "wsg",
    kind: "contest",
    exhibitor_id: "first",
    exhibitor_number: 20,
    approval_status: "accepted",
  };
  const bloom = {
    ...base,
    registration_data: {
      category: "Michigan in Bloom",
      project_title: "Field of tulips",
    },
  };
  const woolClass = "Wool A1 · English spinner’s sample";
  const wool = { ...base, registration_data: { category: woolClass } };
  const otherExhibitor = {
    ...wool,
    exhibitor_id: "second",
    exhibitor_number: 100,
  };
  const rows = [otherExhibitor, bloom, wool, wool];
  const byCategory = wsgCommentCards(rows, "wsg", { order: "category" });
  if (
    byCategory.map((card) => card.exhibitorNumber).join() !==
      "20,20,100,20"
  ) throw new Error("The cards did not sort by class.");
  const woolCards = wsgCommentCards(rows, "wsg", { category: woolClass });
  if (
    woolCards.map((card) => card.entryNumber).join() !== "1,2,1" ||
    woolCards.map((card) => card.totalEntries).join() !== "2,2,1"
  ) {
    throw new Error("A category selection changed entry numbering.");
  }
  const exhibitorCards = wsgCommentCards(rows, "wsg", {
    exhibitorNumber: 100,
  });
  if (
    exhibitorCards.length !== 1 ||
    exhibitorCards[0].exhibitorNumber !== 100
  ) {
    throw new Error("The exhibitor selection returned the wrong cards.");
  }

  const template = await testCommentCardTemplate();
  const categoryPdf = await PDFDocument.load(
    await renderWsgCommentCards(byCategory, template),
  );
  if (categoryPdf.getPageCount() !== 4) {
    throw new Error("A full category batch should fit on two sheets.");
  }
  const bytes = await renderWsgCommentCards(
    wsgCommentCards(rows, "wsg", { order: "exhibitor" }),
    template,
  );
  const document = await getDocumentProxy(bytes);
  const text = async (page: number) =>
    (await (await document.getPage(page)).getTextContent()).items
      .map((item) => "str" in item ? item.str : "").join(" ");
  if (
    document.numPages !== 6 || !(await text(1)).includes("Wool A1") ||
    !(await text(3)).includes("Field of tulips") ||
    !(await text(5)).includes("100")
  ) {
    throw new Error(
      "Expected separate duplex sheets in exhibitor order.",
    );
  }
});

Deno.test("prints the Michigan in Bloom scorecard with one heading and the 100-point rubric on every back", async () => {
  const row = {
    offering_id: "wsg",
    kind: "contest",
    exhibitor_id: "artist",
    exhibitor_number: 7123,
    approval_status: "accepted",
    registration_data: { category: "Michigan in Bloom" },
  };
  const pdf = await getDocumentProxy(
    await renderWsgCommentCards(
      wsgCommentCards([row, row, row], "wsg"),
    ),
  );
  const text = async (page: number) =>
    (await (await pdf.getPage(page)).getTextContent()).items
      .map((item) => "str" in item ? item.str : "").join(" ").replace(
        /\s+/g,
        " ",
      );
  const back = await text(2);
  if (
    [await text(1), back].some((page) => page.includes("2027 NATIONALS WSG"))
  ) {
    throw new Error("The old title is still printed.");
  }
  for (
    const label of [
      "JUDGING & COMMENTS",
      "Interpretation of theme",
      "Creativity and originality",
      "Craftsmanship and execution",
      "Effective use of Angora fiber",
      "Overall presentation",
      "TOTAL SCORE",
      "Strengths / what worked well:",
      "Suggestions / additional comments:",
      "Place:",
      "/ 30",
      "/ 15",
      "/ 5",
      "/ 100",
    ]
  ) {
    if (back.split(label).length - 1 !== 3) {
      throw new Error(`Expected one ${label} on each of three judging backs.`);
    }
  }
  if (back.split("/ 25").length - 1 !== 6) {
    throw new Error("Expected two 25-point fields on each card.");
  }
});
