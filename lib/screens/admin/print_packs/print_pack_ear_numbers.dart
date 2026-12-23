const blankPrintedEarNumber = 'print_ear_number_blank';

bool printPackLeavesEarNumbersBlank(Map<String, dynamic> entry) =>
    entry[blankPrintedEarNumber] == true;

String printPackEarNumber(Map<String, dynamic> entry) =>
    printPackLeavesEarNumbersBlank(entry)
    ? ''
    : (entry['tattoo'] ?? '').toString().trim();
