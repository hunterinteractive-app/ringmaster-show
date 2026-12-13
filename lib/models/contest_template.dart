import 'show_addon.dart';
import 'contest_settings.dart';

/// Editable starting points. Event-specific rules are configured by the secretary.
enum ContestTemplate {
  rabbitJudging,
  showmanship,
  costume,
  royalty,
  breedId,
  skillathon,
  presentation,
  individualQuizbowl,
  teamJudging,
  teamBreedId,
  teamQuizbowl,
  educational,
  artCraft,
  woolSkeinGarment,
  photography,
  creativeWriting,
  illustratedTalk,
  shirtDesign,
  rabbitManagement,
  cavyManagement,
  achievement,
  breederAward;

  String get title => switch (this) {
    rabbitJudging => 'Rabbit Judging (Individual)',
    showmanship => 'Rabbit/Cavy Showmanship',
    costume => 'Rabbit/Cavy Costume Contest',
    royalty => 'Royalty',
    breedId => 'Breed Identification',
    skillathon => 'Skill-a-Thon',
    presentation => 'Presentation',
    individualQuizbowl => 'Individual Quizbowl',
    teamJudging => 'Team Judging',
    teamBreedId => 'Team Breed Identification',
    teamQuizbowl => 'Team Quizbowl',
    educational => 'Educational Exhibit',
    artCraft => 'Art / Craft',
    woolSkeinGarment => 'Wool, Skein & Garment',
    photography => 'Photography',
    creativeWriting => 'Creative Writing',
    illustratedTalk => 'Illustrated Talk',
    shirtDesign => 'T-Shirt Design',
    rabbitManagement => 'Rabbit Management',
    cavyManagement => 'Cavy Management',
    achievement => 'Achievement',
    breederAward => 'Youth Breeder Award',
  };
  String get group => switch (this) {
    teamJudging || teamBreedId || teamQuizbowl => 'Teams',
    educational ||
    artCraft ||
    woolSkeinGarment ||
    photography ||
    creativeWriting ||
    illustratedTalk ||
    shirtDesign => 'Projects',
    rabbitManagement ||
    cavyManagement ||
    achievement ||
    breederAward => 'Applications',
    _ => 'Individual',
  };
  String get summary => switch (group) {
    'Teams' => 'Team name, coordinator, members, and alternates.',
    'Projects' =>
      'Project details, categories, and editable submission questions.',
    'Applications' =>
      'Application questions, supporting documents, and optional approval.',
    _ =>
      this == royalty
          ? 'Individual entry with customizable divisions and named awards.'
          : 'Individual entry with editable divisions and requirements.',
  };

  ShowAddon createDraft() {
    if (this == woolSkeinGarment) return _woolSkeinGarmentDraft();

    final team = group == 'Teams';
    final project = group == 'Projects';
    final application = group == 'Applications';
    final config = ContestSettings({
      'group': group,
      'entry_type': team
          ? 'team'
          : project
          ? 'project'
          : 'individual',
    });
    if (team) {
      config.data.addAll({
        'team_min': 3,
        'team_max': 4,
        'team_alternates': 0,
        'team_age_rule': 'oldest',
      });
    }
    if (project) config.data['category_limit'] = 1;
    if (application) config.data['requires_approval'] = true;
    if (this == royalty) {
      config.data['awards'] = [
        for (final name in [
          'King',
          'Queen',
          'Duke',
          'Duchess',
          'Prince',
          'Princess',
          'Lord',
          'Lady',
        ])
          {'name': name, 'recipients': 1, 'scope': 'contest'},
      ];
    }
    final categories = switch (this) {
      educational => ['Display', 'Game', 'Poster'],
      artCraft => ['Drawing', 'Painting', 'Sculpture', 'Craft'],
      photography => ['Black & White', 'Color', 'Photo Series'],
      creativeWriting => ['Poem', 'Short Story'],
      shirtDesign => ['Participant', 'Volunteer'],
      _ => <String>[],
    };
    if (categories.isNotEmpty) config.data['categories'] = categories;
    if (this == breederAward) {
      config.data.addAll({
        'animal_sources': ['entered', 'own'],
        'animal_roles': ['Doe / Sow', 'Offspring 1', 'Offspring 2'],
      });
    }
    return ShowAddon(
      kind: 'contest',
      name: title,
      description: switch (this) {
        royalty =>
          'Register the exhibitor for Royalty. Review the divisions, required activities, and application instructions for this show.',
        showmanship =>
          'Choose your division and the entered rabbit or cavy you will use for showmanship.',
        costume =>
          'Choose the entered rabbit or cavy you will use and select a costume category.',
        _ =>
          team
              ? 'Register your team and roster. Review the team size, division, and participation requirements.'
              : project
              ? 'Register your project and complete the submission requirements below.'
              : 'Register as an individual and complete the questions below.',
      },
      maxPerExhibitor: project
          ? (categories.isEmpty ? 1 : categories.length)
          : 1,
      divisions: this == costume || application
          ? []
          : this == royalty
          ? [
              'King / Queen',
              'Duke / Duchess',
              'Prince / Princess',
              'Lord / Lady',
            ]
          : ['Junior', 'Intermediate', 'Senior'],
      requiresAnimalEntry: this == showmanship || this == costume,
      animalSelection:
          this == showmanship || this == costume || this == breederAward
          ? 'required'
          : 'none',
      contestSettings: config,
      fields: this == costume
          ? [
              ContestField(
                label: 'Costume category',
                type: 'select',
                required: true,
                options: [
                  'Rodeo theme',
                  'Elaborate costume',
                  'Funny costume',
                  'Character impersonation',
                  'Colorful costume',
                ],
              ),
              ContestField(label: 'Costume title', required: true),
              ContestField(label: 'Costume description', type: 'long_text'),
            ]
          : [
              if (!team && !project && !application)
                ContestField(
                  label: 'Age on contest date',
                  type: 'number',
                  required: true,
                ),
              ContestField(label: 'Club or chapter'),
              if (this == royalty || application)
                ContestField(label: 'Application', type: 'file'),
              if (this == royalty)
                ContestField(label: 'Portrait photo', type: 'file'),
              if (project)
                ContestField(label: 'Project description', type: 'long_text'),
              if (this == illustratedTalk)
                ContestField(label: 'Video link', type: 'url', required: true),
              if (project && this != illustratedTalk)
                ContestField(label: 'Supporting file', type: 'file'),
              if (this == breederAward)
                ContestField(
                  label: 'Describe your breeding goals and records',
                  type: 'long_text',
                  required: true,
                  maxLength: 12000,
                ),
            ],
    );
  }

  ShowAddon _woolSkeinGarmentDraft() => ShowAddon(
    kind: 'contest',
    name: title,
    description:
        'Register each item in its judging class. Open and Youth compete together. Bring a separate comment card for each item.',
    maxPerExhibitor: 999,
    contestSettings: ContestSettings({
      'group': group,
      'entry_type': 'project',
      'report_format': 'narbc_wsg',
      'places': 10,
      'categories': [
        for (final (code, breed) in const [
          ('A', 'English'),
          ('B', 'French'),
          ('C', 'Giant'),
          ('D', 'Satin'),
        ]) ...[
          'Wool ${code}1 · $breed spinner’s sample',
          'Wool ${code}2 · $breed whole fleece',
        ],
        for (final (code, fiber) in const [
          ('A', '100% Angora, natural'),
          ('B', '100% Angora, dyed'),
          ('C', 'Carded Angora blend'),
          ('D', 'Angora plied with other fiber'),
        ]) ...[
          'Skein ${code}1 · $fiber, fine (1–2 ply)',
          'Skein ${code}2 · $fiber, medium/bulky (2–3 ply)',
          'Skein ${code}3 · $fiber, novelty or other ply',
        ],
        'Skein E · Novice spinner',
        'Garment A1 · Large wearable, 100% Angora',
        'Garment A2 · Large wearable, Angora blend',
        'Garment B1 · Small wearable, 100% Angora',
        'Garment B2 · Small wearable, Angora blend',
        'Garment C · Baby or children’s item',
        'Garment D1 · Cottage, entrant-raised Angora',
        'Garment D2 · Cottage, other Angora source',
        'Garment E1 · Handwoven large wearable',
        'Garment E2 · Handwoven small wearable',
        'Garment F1 · Felted large wearable',
        'Garment F2 · Felted small wearable',
        'Garment G · Novelty',
        'Processed Fiber A · Blended batt',
        'Processed Fiber B · Textured batt',
        'Processed Fiber C · Art batt',
        'Processed Fiber D · Color scheme batt with inspiration photo',
        'Michigan in Bloom',
      ],
      'awards': [
        for (final name in [
          'Best Wool',
          'Best Skein',
          'Best Garment',
          'Best in Show',
          'Judge’s Choice',
        ])
          {'name': name, 'recipients': 1, 'scope': 'contest'},
      ],
    }),
    fields: [
      ContestField(
        id: 'wsg_fiber_content',
        label: 'Fiber content (breed/color)',
        required: true,
      ),
      ContestField(
        id: 'wsg_yarn_weight',
        label: 'Yarn weight',
        type: 'select',
        options: ['Fine', 'Medium', 'Novelty'],
        wsgClassFamilies: ['skein', 'garment'],
      ),
      ContestField(
        id: 'wsg_approx_wpi',
        label: 'Approx. WPI',
        type: 'number',
        wsgClassFamilies: ['skein'],
      ),
      ContestField(
        id: 'wsg_yards',
        label: 'Yards',
        type: 'number',
        wsgClassFamilies: ['skein', 'garment'],
      ),
      ContestField(
        id: 'wsg_fiber_preparation',
        label: 'How fiber was prepared',
        type: 'long_text',
        wsgClassFamilies: ['skein', 'garment', 'processedFiber'],
      ),
      ContestField(
        id: 'wsg_techniques',
        label: 'Techniques used',
        type: 'long_text',
        wsgClassFamilies: ['skein'],
      ),
      ContestField(
        id: 'wsg_pattern_name_and_author',
        label: 'Name of pattern and author',
        wsgGarmentOnly: true,
      ),
      ContestField(
        id: 'wsg_construction_techniques',
        label: 'Construction techniques',
        type: 'long_text',
        wsgGarmentOnly: true,
      ),
      ContestField(
        id: 'wsg_fiber_discipline',
        label: 'Fiber Discipline',
        wsgClassFamilies: ['michiganInBloom'],
      ),
      ContestField(
        id: 'wsg_artists_statement',
        label: "Artist's Statement (no names)",
        type: 'long_text',
        wsgClassFamilies: ['michiganInBloom'],
      ),
      ContestField(
        id: 'wsg_other_fiber',
        label: 'Other Fiber',
        wsgClassFamilies: ['michiganInBloom'],
      ),
      ContestField(
        id: 'wsg_also_entered_regular',
        label: 'Also entered in regular WSG',
        type: 'select',
        options: ['Yes', 'No'],
        wsgClassFamilies: ['michiganInBloom'],
      ),
    ],
  );
}
