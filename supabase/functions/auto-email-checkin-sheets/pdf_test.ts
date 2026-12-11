import { buildPdfBytes } from "./pdf.ts";

async function readPdfText(pdf: Uint8Array): Promise<string | undefined> {
  const permission = await Deno.permissions.query({
    name: "run",
    command: "pdftotext",
  });
  if (permission.state !== "granted") return;
  const child = new Deno.Command("pdftotext", {
    args: ["-layout", "-", "-"],
    stdin: "piped",
    stdout: "piped",
    stderr: "piped",
  }).spawn();
  const input = child.stdin.getWriter();
  const [output] = await Promise.all([
    child.output(),
    input.write(pdf).then(() => input.close()),
  ]);
  if (!output.success) throw new Error(new TextDecoder().decode(output.stderr));
  return new TextDecoder().decode(output.stdout);
}

Deno.test("scheduled wave sheet renders with all wave information", async () => {
  const pdf = await buildPdfBytes({
    show: {
      name: "Houston Wave Preview",
      timezone: "America/Chicago",
      secretary_name: "Show Secretary",
    },
    sectionLabel: "Wave 2",
    wave: {
      wave_number: 2,
      checkin_starts_at: "2027-03-10T14:00:00Z",
      checkin_ends_at: "2027-03-10T16:00:00Z",
      show_date: "2027-03-11",
      checkout_date: "2027-03-12",
    },
    entries: Array.from({ length: 22 }, (_, i) => ({
      entry_id: `e${i}`,
      exhibitor_label: "Test Exhibitor",
      exhibitor_number: 1096,
      section_id: "open-a",
      section_kind: "open",
      section_letter: "A",
      breed: i % 2 ? "American" : "Himalayan",
      tattoo: `W${i + 1}`,
      class_name: "Senior",
      sex: "Buck",
      variety: "Black",
      balance_due_all_shows: 0,
      balance_due_this_show: 0,
    })),
  });
  if (
    pdf.length < 1000 || new TextDecoder().decode(pdf.slice(0, 5)) !== "%PDF-"
  ) throw new Error(`Expected PDF, received ${pdf.length} bytes`);
  const text = await readPdfText(pdf);
  if (text) {
    const pages = text.split("\f").filter((page) => page.trim());
    if (
      pages.length < 2 ||
      pages.some((page) =>
        !/^\s*Open A\s*$/m.test(page) || !/Ear #\s+Coop #/.test(page)
      )
    ) {
      throw new Error(
        "Each page must repeat the show heading and table header",
      );
    }
  }
  const output = Deno.env.get("WAVE_EMAIL_PDF_PREVIEW");
  if (output) await Deno.writeFile(output, pdf);
});

Deno.test("normal emailed sheet retains its layout with a long name and account number", async () => {
  const pdf = await buildPdfBytes({
    show: { name: "Normal Check-In Preview", secretary_name: "Show Secretary" },
    sectionLabel: "All Shows",
    entries: [{
      exhibitor_label: "Alexandria and Christopher Example Family Rabbitry 2",
      exhibitor_number: 12003,
      tattoo: "NORMAL-1",
      breed: "Dutch",
      class_name: "Senior",
      sex: "Buck",
      variety: "Black",
      balance_due_all_shows: 21,
      balance_due_this_show: 21,
    }],
  });
  if (pdf.length < 1000) throw new Error("Expected a complete normal sheet");
  const output = Deno.env.get("NORMAL_EMAIL_PDF_PREVIEW");
  if (output) await Deno.writeFile(output, pdf);
});

Deno.test("emailed sheets sort by show, breed, group, variety, and sex", async () => {
  const entry = {
    exhibitor_label: "Test Exhibitor",
    tattoo: "ANGORA1",
    breed: "English Angora",
    animal_id: "rabbit",
    section_kind: "open",
    class_name: "Senior",
    variety: "White",
    variety_sort_order: 2,
  };
  const openA = { section_id: "a", section_letter: "A", section_sort_order: 2 };
  const openB = { section_id: "b", section_letter: "B", section_sort_order: 1 };
  const pdf = await buildPdfBytes({
    show: { name: "Fur/Wool Check-In Preview" },
    sectionLabel: "All Shows",
    entries: [
      { ...entry, ...openA, is_fur: true, fur_variety: "Colored" },
      { ...entry, ...openB, is_fur: true, animal_sex: "Doe" },
      { ...entry, ...openA, sex: "Buck" },
      {
        ...entry,
        ...openA,
        animal_id: "french-angora",
        breed: "French Angora",
        tattoo: "ANGORA2",
        sex: "Doe",
      },
      {
        ...entry,
        ...openA,
        animal_id: "second-english-angora",
        tattoo: "ANGORA3",
        sex: "Doe",
      },
      {
        ...entry,
        ...openA,
        animal_id: "colored-doe",
        tattoo: "ANGORA4",
        variety: "Colored",
        variety_sort_order: 1,
        sex: "Doe",
      },
      {
        ...entry,
        ...openA,
        animal_id: "white-buck",
        tattoo: "ANGORA5",
        sex: "Buck",
      },
      {
        ...entry,
        ...openA,
        animal_id: "group-first",
        tattoo: "ANGORA6",
        group_name: "Z Group",
        group_sort_order: 1,
        sex: "Doe",
      },
      {
        ...entry,
        ...openA,
        animal_id: "group-second",
        tattoo: "ANGORA7",
        group_name: "A Group",
        group_sort_order: 2,
        sex: "Buck",
      },
    ],
  });
  if (pdf.length < 1000) throw new Error("Expected a complete check-in sheet");

  const text = await readPdfText(pdf);
  if (!text) return;
  if (!/Number Entered\s+9/.test(text)) {
    throw new Error("The entry count must include the paired Fur/Wool entry");
  }
  const rows = text.split("\n").map((line) => line.trim().replace(/\s+/g, " "))
    .filter((line) => /^(?:Open [AB]$|ANGORA[1-7] )/.test(line));
  const expected = [
    "Open B",
    "ANGORA1 English Angora White Fur / Wool Doe X",
    "Open A",
    "ANGORA6 English Angora Z Group / White Senior Doe",
    "ANGORA7 English Angora A Group / White Senior Buck",
    "ANGORA4 English Angora Colored Senior Doe",
    "ANGORA1 English Angora White (Fur/Wool: Colored) Senior Buck X",
    "ANGORA5 English Angora White Senior Buck",
    "ANGORA3 English Angora White Senior Doe",
    "ANGORA2 French Angora White Senior Doe",
  ];
  if (rows.join("\n") !== expected.join("\n")) {
    throw new Error(`Unexpected check-in rows:\n${rows.join("\n")}`);
  }
});
