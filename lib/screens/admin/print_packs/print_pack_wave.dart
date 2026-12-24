import 'package:ringmaster_show/services/show_wave_schedule.dart';

const houstonYouthBreedingShowId = '275bbfe9-6ef7-4c86-b914-23afee7ceffc';

/// A saved breed assignment used for printing, including before check-in is enabled.
class PrintPackWave {
  PrintPackWave._(this.id, this.number, List<WaveBreed> breeds)
    : breedNames = List.unmodifiable(breeds.map((breed) => breed.name)),
      _breedKeys = {
        for (final breed in breeds) _breedKey(breed.species, breed.name),
      };

  final String id;
  final int number;
  final List<String> breedNames;
  final Set<(String, String)> _breedKeys;

  String get name => 'Wave $number';
  String get fileSuffix => '_wave_$number';
  String get optionLabel =>
      '$name (${breedNames.length} ${breedNames.length == 1 ? 'breed' : 'breeds'})';

  String labelFor(String label) => '$label • $name';

  bool includes(Map<String, dynamic> entry) {
    final breed = (entry['breed'] ?? '').toString().trim();
    return _breedKeys.contains(
      _breedKey(entry['species'], breed.isEmpty ? entry['breed_name'] : breed),
    );
  }

  static (String, String) _breedKey(Object? species, Object? breed) => (
    (species ?? '').toString().trim().toLowerCase(),
    (breed ?? '').toString().trim().toLowerCase(),
  );

  static List<PrintPackWave> forShow(String showId, ShowWaveSchedule schedule) {
    if (showId != houstonYouthBreedingShowId) return const [];

    final byWave = <String, List<WaveBreed>>{};
    for (final breed in schedule.breeds) {
      final id = breed.waveId;
      if (id != null) byWave.putIfAbsent(id, () => []).add(breed);
    }
    return [
      for (final wave in schedule.waves)
        if (byWave[wave.id] case final breeds?)
          PrintPackWave._(wave.id, wave.number, breeds),
    ]..sort((a, b) => a.number.compareTo(b.number));
  }
}
