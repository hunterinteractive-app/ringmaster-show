const houstonYouthMeatPenShowId = '373e7ed1-5528-401d-90ed-8d9a12881d78';

bool printPackLeavesEarNumbersBlank(String showId) =>
    showId == houstonYouthMeatPenShowId;

String printPackEarNumber(String showId, String earNumber) =>
    printPackLeavesEarNumbersBlank(showId) ? '' : earNumber;
