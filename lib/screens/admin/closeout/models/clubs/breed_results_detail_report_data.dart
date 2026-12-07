// lib/screens/admin/closeout/data/loaders/breed_results_detail_report_data.dart

class BreedResultsDetailReportData {
  final String showId;
  final String breedName;
  final String species;
  final String scope;
  final String showLetter;
  final String judgeName;

  final String arbaSanction;
  final String nationalClubSanction;
  final String breedSanctionNumber;
  final String breedClubName;
  final String hostClubName;
  final String showLocation;
  final String secretaryName;
  final String secretaryEmail;
  final String secretaryPhone;

  final List<BreedAward> breedAwards;
  final List<VarietySection> varieties;
  final List<BreedResultsDetailSection> sections;
  final bool noResultsFound;

  const BreedResultsDetailReportData({
    required this.showId,
    required this.breedName,
    this.species = 'rabbit',
    required this.scope,
    required this.showLetter,
    required this.judgeName,
    this.arbaSanction = '',
    this.nationalClubSanction = '',
    this.breedSanctionNumber = '',
    this.breedClubName = '',
    this.hostClubName = '',
    this.showLocation = '',
    this.secretaryName = '',
    this.secretaryEmail = '',
    this.secretaryPhone = '',
    required this.breedAwards,
    required this.varieties,
    this.sections = const [],
    this.noResultsFound = false,
  });
}

class BreedResultsDetailSection {
  final String showLetter;
  final String judgeName;
  final int totalAnimalsShown;
  final List<BreedAward> breedAwards;
  final List<VarietySection> varieties;
  final ({int juniors, int seniors})? breedAgeHeadcounts;
  final List<BreedDisqualification> disqualifications;
  final List<String> zeroPointExhibitors;
  final bool noResultsFound;

  const BreedResultsDetailSection({
    required this.showLetter,
    required this.judgeName,
    this.totalAnimalsShown = 0,
    required this.breedAwards,
    required this.varieties,
    this.breedAgeHeadcounts,
    this.disqualifications = const [],
    this.zeroPointExhibitors = const [],
    this.noResultsFound = false,
  });
}

class BreedDisqualification {
  final String animal;
  final String exhibitorName;
  final String breedName;
  final String variety;
  final String className;
  final String sex;
  final String reason;

  const BreedDisqualification({
    required this.animal,
    required this.exhibitorName,
    required this.breedName,
    required this.variety,
    required this.className,
    required this.sex,
    required this.reason,
  });
}

class BreedAward {
  final int groupSortOrder;
  final int varietySortOrder;
  final String award;
  final String animal;
  final String breedName;

  /// The breed group the award belongs to. This is used to keep Best of
  /// Group and Best Opposite Sex of Group paired in the report.
  final String groupName;
  final String className;
  final String exhibitorName;
  final String sex;
  final String variety;
  final String pointsCategory;
  final bool isFurOrWool;
  final int animalsJudged;
  final int exhibitorsJudged;
  final double pointsEarned;

  const BreedAward({
    this.groupSortOrder = 9999,
    this.varietySortOrder = 9999,
    required this.award,
    required this.animal,
    this.breedName = '',
    this.groupName = '',
    required this.className,
    required this.exhibitorName,
    this.sex = '',
    this.variety = '',
    this.pointsCategory = '',
    this.isFurOrWool = false,
    this.animalsJudged = 0,
    this.exhibitorsJudged = 0,
    this.pointsEarned = 0,
  });
}

class VarietySection {
  final String varietyName;
  final bool? recognitionEligible;
  final List<BreedAward> awards;
  final List<SexSection> sexSections;

  const VarietySection({
    required this.varietyName,
    this.recognitionEligible,
    required this.awards,
    required this.sexSections,
  });
}

class SexSection {
  final String sexLabel;
  final List<ClassSection> classes;

  const SexSection({required this.sexLabel, required this.classes});
}

class ClassSection {
  final String className;
  final int entryCount;
  final int placedCount;
  final int animalsJudged;
  final int exhibitorsJudged;
  final List<ClassEntry> rows;

  const ClassSection({
    required this.className,
    required this.entryCount,
    required this.placedCount,
    required this.animalsJudged,
    required this.exhibitorsJudged,
    required this.rows,
  });
}

class ClassEntry {
  final String place;
  final String animal;
  final String exhibitorName;
  final String sex;
  final String variety;
  final String pointsCategory;
  final bool isFurOrWool;
  final double pointsEarned;

  const ClassEntry({
    required this.place,
    required this.animal,
    required this.exhibitorName,
    this.sex = '',
    this.variety = '',
    this.pointsCategory = '',
    this.isFurOrWool = false,
    this.pointsEarned = 0,
  });
}
