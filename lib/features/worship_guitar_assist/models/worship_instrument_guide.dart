class WorshipInstrumentGuide {
  const WorshipInstrumentGuide({
    required this.section,
    required this.progression,
    required this.rhythmGuitar,
    required this.leadGuitar,
    required this.bass,
    required this.keyboard,
    required this.drums,
  });

  final String section;
  final String progression;
  final String rhythmGuitar;
  final String leadGuitar;
  final String bass;
  final String keyboard;
  final String drums;

  String get copyText {
    return [
      '$section:',
      if (progression.trim().isNotEmpty) 'Progression: $progression',
      'Rhythm Guitar: $rhythmGuitar',
      'Lead Guitar: $leadGuitar',
      'Bass: $bass',
      'Keyboard: $keyboard',
      'Drums: $drums',
    ].join('\n');
  }
}
