import '../models/song.dart';
import 'song_content_normalizer.dart';

class WorshipArtistSeed {
  final String name;
  final String region;
  final String language;
  final String ministryType;
  final List<String> sampleSongs;

  const WorshipArtistSeed({
    required this.name,
    required this.region,
    required this.language,
    required this.ministryType,
    this.sampleSongs = const [],
  });
}

class SongImportQcReport {
  final int totalSongs;
  final int acceptedSongs;
  final int skippedDuplicates;
  final int skippedNonWorship;
  final int incompleteLyrics;
  final int sanitizedTiming;
  final List<String> notes;

  const SongImportQcReport({
    required this.totalSongs,
    required this.acceptedSongs,
    required this.skippedDuplicates,
    required this.skippedNonWorship,
    required this.incompleteLyrics,
    required this.sanitizedTiming,
    required this.notes,
  });

  bool get hasSkippedSongs => skippedDuplicates > 0 || skippedNonWorship > 0;

  String get summary {
    final parts = <String>[
      'Accepted $acceptedSongs of $totalSongs song(s)',
      if (skippedDuplicates > 0) 'Skipped $skippedDuplicates duplicate(s)',
      if (skippedNonWorship > 0)
        'Skipped $skippedNonWorship non-worship song(s)',
      if (incompleteLyrics > 0) '$incompleteLyrics need lyrics section review',
      if (sanitizedTiming > 0)
        'Cleared unverified BPM/time for $sanitizedTiming song(s)',
    ];
    return parts.join(' • ');
  }
}

class WorshipSongQualityService {
  const WorshipSongQualityService._();

  static const expectedSections = <String>[
    'Intro',
    'Verse',
    'Pre-Chorus',
    'Chorus',
    'Instrumental',
    'Bridge',
    'Outro',
  ];

  static const artistSeeds = <WorshipArtistSeed>[
    WorshipArtistSeed(
        name: 'Hillsong Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Hillsong UNITED',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Hillsong Young & Free',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Planetshakers',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'planetboom',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Bethel Music',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Elevation Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Jesus Culture',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Maverick City Music',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Passion',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Gateway Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'The Belonging Co',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'UPPERROOM',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Housefires',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Vertical Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'New Life Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Vineyard Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'North Point Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Red Rocks Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Austin Stone Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Church of the City',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Mosaic MSC',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'VOUS Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'SEU Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Transformation Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'River Valley Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Saddleback Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'NewSpring Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Lakewood Music',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Cross Point Music',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Covenant Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Influence Music',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Circuit Rider Music',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Jesus Image',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Kingdom Culture Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Legacy Nashville',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'SANCTUARY Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Rock City Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Breakaway Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Campus Rush Music',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'ONE HOUSE',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'All Nations Music',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Black Voices Movement',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'United Pursuit',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'The Worship Initiative',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Shane & Shane',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'All Sons & Daughters',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Leeland',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'We The Kingdom',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Rend Collective',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'CityAlight',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Citipointe Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Gas Street Music',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'HTB Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'KXC',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'KXC Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Worship Central',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'LIFE Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Soul Survivor',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Delirious?',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'The City Harmonic',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Urban Rescue',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Bellarive',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Fee',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'I AM THEY',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'The McClures',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'LUMINS',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Stockholm Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'ZOE Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Grace City',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Grace City Music',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Engedi Music',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Community Music',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Cross Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Madison Street Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Seacoast Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Central Live',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'CCV Music',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Thrive Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Vive Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Canyon Hills Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Harvest Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Gather Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Evergreen LA',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Zeal Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Sound Chapel',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Sons of Sunday',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'The Heritage',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'One Voice INT',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Casa Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Crossroads Music',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Greenhouse Prayer Room',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Gateway ALL IN',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Generation 12',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Vintage Worship',
        region: 'International',
        language: 'English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Victory Worship',
        region: 'Philippines',
        language: 'English and Tagalog',
        ministryType: 'Praise and worship',
        sampleSongs: const [
          'Lilim',
          'Maghari',
          'Dakila',
          'Sa’Yo Lamang',
          'Pangako'
        ]),
    WorshipArtistSeed(
        name: 'Musikatha',
        region: 'Philippines',
        language: 'Mainly Tagalog',
        ministryType: 'Praise and worship',
        sampleSongs: const [
          'Pupurihin Ka sa Awit',
          'Sukdulang Biyaya',
          'Banal Mong Tahanan',
          'Salamat Panginoon',
          'Awit ng Pagsamba'
        ]),
    WorshipArtistSeed(
        name: 'Malayang Pilipino Music',
        region: 'Philippines',
        language: 'Tagalog and English',
        ministryType: 'Praise and worship',
        sampleSongs: const [
          'Salamat Salamat',
          'Hinahanap Ko',
          'Kay Saya-Saya',
          'Ang Lahat Ay Magsasaya',
          'Itataas Ihahayag'
        ]),
    WorshipArtistSeed(
        name: 'JIL Worship',
        region: 'Philippines',
        language: 'Tagalog and English',
        ministryType: 'Praise and worship',
        sampleSongs: const [
          'Itataas',
          'Itatanghal',
          'Isisigaw',
          'Dakilang Hari',
          'Walang Katulad Mo'
        ]),
    WorshipArtistSeed(
        name: 'Hope Filipino Worship',
        region: 'Philippines',
        language: 'Mainly Tagalog',
        ministryType: 'Praise and worship',
        sampleSongs: const [
          'Diyos Ka sa Amin',
          'Papuri Kay Yahweh',
          'Dakila Ka',
          'Karapat-Dapat',
          'Di Nagkukulang'
        ]),
    WorshipArtistSeed(
        name: 'Faithmusic Manila',
        region: 'Philippines',
        language: 'Mainly Tagalog',
        ministryType: 'Praise and worship',
        sampleSongs: const [
          'Kay Buti Mo',
          'Kaligtasan',
          'Sa’Yo Hesus',
          'Biyaya Mo',
          'Ikaw ang Lahat'
        ]),
    WorshipArtistSeed(
        name: 'Jesus One Generation',
        region: 'Philippines',
        language: 'Mainly Tagalog',
        ministryType: 'Praise and worship',
        sampleSongs: const [
          'Diyos Inibig Mo',
          'Hesus sa Buhay Ko',
          'Sabik sa Presensya Mo',
          'Diyos ng Kabutihan',
          'Mga Pangako Mo'
        ]),
    WorshipArtistSeed(
        name: 'Papuri! Singers',
        region: 'Philippines',
        language: 'Mainly Tagalog',
        ministryType: 'Praise and worship',
        sampleSongs: const ['Hesus', 'Dakilang Katapatan']),
    WorshipArtistSeed(
        name: 'Feast Worship',
        region: 'Philippines',
        language: 'English and Filipino',
        ministryType: 'Praise and worship',
        sampleSongs: const [
          'Pahinga',
          'Holy Spirit Come',
          'Let Your Glory Come'
        ]),
    WorshipArtistSeed(
        name: 'Bukas Palad Music Ministry',
        region: 'Philippines',
        language: 'Filipino and English',
        ministryType: 'Praise and worship',
        sampleSongs: const [
          'Awit ng Paghahangad',
          'Sa Tahanan ng Poon',
          'Magpasalamat sa Kanya',
          'Christify'
        ]),
    WorshipArtistSeed(
        name: 'Himig Heswita',
        region: 'Philippines',
        language: 'Filipino and English',
        ministryType: 'Praise and worship',
        sampleSongs: const [
          'Thy Love and Thy Grace',
          'Kabanal-banalang Puso ni Hesus'
        ]),
    WorshipArtistSeed(
        name: 'Hangad',
        region: 'Philippines',
        language: 'Filipino and English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'New Life Music Philippines',
        region: 'Philippines',
        language: 'English and Filipino',
        ministryType: 'Praise and worship',
        sampleSongs: const [
          'Pag-Asa ng Pasko',
          'River',
          'Captain of My Soul',
          'Shifting'
        ]),
    WorshipArtistSeed(
        name: 'Every Nation Music',
        region: 'Philippines',
        language: 'English and local languages',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Spring Worship',
        region: 'Philippines',
        language: 'Mainly Tagalog',
        ministryType: 'Praise and worship',
        sampleSongs: const ['Nararapat']),
    WorshipArtistSeed(
        name: 'AWAKE84',
        region: 'Philippines',
        language: 'Mainly English',
        ministryType: 'Praise and worship',
        sampleSongs: const ['Move in Miracles', 'Grace Abounds', 'Breathe']),
    WorshipArtistSeed(
        name: 'Musikatha Singers',
        region: 'Philippines',
        language: 'Tagalog',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Jesuit Music Ministry',
        region: 'Philippines',
        language: 'Filipino and English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Ateneo Chamber Singers',
        region: 'Philippines',
        language: 'Filipino and English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Young Voices of the Philippines',
        region: 'Philippines',
        language: 'Filipino and English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'New Life Music PH',
        region: 'Philippines',
        language: 'English and Filipino',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Victory Kids Worship',
        region: 'Philippines',
        language: 'English and Filipino',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Feast Music Ministry',
        region: 'Philippines',
        language: 'English and Filipino',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'JIL Music Ministry',
        region: 'Philippines',
        language: 'Tagalog and English',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Hope Singapore Filipino Worship',
        region: 'Philippines',
        language: 'Tagalog',
        ministryType: 'Praise and worship'),
    WorshipArtistSeed(
        name: 'Every Nation Campus Music',
        region: 'Philippines',
        language: 'English',
        ministryType: 'Praise and worship'),
  ];

  static String canonicalText(String value) {
    return value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  }

  static String canonicalTitle(String value) {
    return canonicalText(SongContentNormalizer.cleanTitle(value));
  }

  static String canonicalArtist(String value) {
    final clean = canonicalText(value);
    return clean.isEmpty ? 'unknown ministry' : clean;
  }

  static String duplicateKey(WorshipSong song) {
    return '${canonicalTitle(song.title)}::${canonicalArtist(song.artist)}';
  }

  static WorshipArtistSeed? artistSeedFor(String artist) {
    final clean = canonicalArtist(artist);
    for (final seed in artistSeeds) {
      if (canonicalArtist(seed.name) == clean) return seed;
    }
    return null;
  }

  static bool isKnownWorshipArtist(String artist) =>
      artistSeedFor(artist) != null;

  static Set<String> sectionsInContent(String content) {
    final sections = <String>{};
    final lines = content.split(RegExp(r'\r?\n'));

    for (final line in lines) {
      final clean = line
          .replaceAll('[', '')
          .replaceAll(']', '')
          .replaceAll(':', '')
          .trim()
          .toLowerCase()
          .replaceAll('-', ' ');

      if (clean == 'intro') sections.add('Intro');
      if (clean.startsWith('verse')) sections.add('Verse');
      if (clean == 'pre chorus' || clean == 'prechorus')
        sections.add('Pre-Chorus');
      if (clean == 'chorus') sections.add('Chorus');
      if (clean == 'instrumental' || clean == 'interlude' || clean == 'tag') {
        sections.add('Instrumental');
      }
      if (clean == 'bridge') sections.add('Bridge');
      if (clean == 'outro') sections.add('Outro');
    }

    return sections;
  }

  static List<String> missingLyricsSections(WorshipSong song) {
    final sections = sectionsInContent(song.content);
    return expectedSections
        .where((section) => !sections.contains(section))
        .toList();
  }

  static bool contentHasBpmMetadata(String content) {
    return RegExp(
      r'(^|\n)\s*\[?\s*(bpm|tempo)\s*:\s*\d+',
      caseSensitive: false,
    ).hasMatch(content);
  }

  static bool contentHasTimeSignatureMetadata(String content) {
    return RegExp(
      r'(^|\n)\s*\[?\s*(time\s*signature|meter|time)\s*:\s*\d+\s*/\s*\d+',
      caseSensitive: false,
    ).hasMatch(content);
  }

  static bool hasTrustedBpm(WorshipSong song) {
    if (song.bpm <= 0) return false;
    if (song.bpm == 72 && !contentHasBpmMetadata(song.content)) return false;
    return true;
  }

  static bool hasTrustedTimeSignature(WorshipSong song) {
    final value = song.timeSignature.trim();
    if (value.isEmpty) return false;
    if (value == '4/4' && !contentHasTimeSignatureMetadata(song.content)) {
      return false;
    }
    return true;
  }

  static WorshipSong sanitizeUnverifiedTiming(WorshipSong song) {
    var changed = false;
    var bpm = song.bpm;
    var timeSignature = song.timeSignature.trim();

    if (!hasTrustedBpm(song)) {
      if (bpm != 0) changed = true;
      bpm = 0;
    }

    if (!hasTrustedTimeSignature(song)) {
      if (timeSignature.isNotEmpty) changed = true;
      timeSignature = '';
    }

    if (!changed) return song;
    return song.copyWith(bpm: bpm, timeSignature: timeSignature);
  }

  static bool isLikelyPraiseWorship(WorshipSong song) {
    if (isKnownWorshipArtist(song.artist)) return true;

    final haystack = [
      song.title,
      song.artist,
      song.tags.join(' '),
      song.content,
    ].join(' ').toLowerCase();

    final worshipWords = <String>[
      'worship',
      'praise',
      'papuri',
      'pagsamba',
      'panginoon',
      'diyos',
      'hesus',
      'jesus',
      'yahweh',
      'lord',
      'god',
      'holy spirit',
      'espiritu',
      'savior',
      'tagapagligtas',
      'dakila',
      'banal',
      'hallelujah',
      'church',
      'ministry',
      'victory worship',
      'musikatha',
      'jil',
    ];

    var score = 0;
    for (final word in worshipWords) {
      if (haystack.contains(word)) score++;
    }

    if (sectionsInContent(song.content).contains('Chorus')) score++;
    if (song.tags.any((tag) => canonicalText(tag).contains('worship')))
      score += 2;
    if (song.tags.any((tag) => canonicalText(tag).contains('praise')))
      score += 2;

    return score >= 2;
  }

  static String canonicalContent(String value) {
    return value
        .replaceAll(RegExp(r'\{[^{}]+\}'), ' ')
        .replaceAll(RegExp(r'\[[^\]]+\]'), ' ')
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();
  }

  static bool hasSameTitleAndArtist(WorshipSong a, WorshipSong b) {
    return canonicalTitle(a.title) == canonicalTitle(b.title) &&
        canonicalArtist(a.artist) == canonicalArtist(b.artist);
  }

  static bool hasSameTitleDifferentArtist(WorshipSong a, WorshipSong b) {
    return canonicalTitle(a.title) == canonicalTitle(b.title) &&
        canonicalArtist(a.artist) != canonicalArtist(b.artist);
  }

  static bool isSameArrangement(WorshipSong a, WorshipSong b) {
    final aContent = canonicalContent(a.content);
    final bContent = canonicalContent(b.content);

    if (aContent.isEmpty || bContent.isEmpty) {
      return false;
    }

    if (aContent == bContent) {
      return true;
    }

    final shorter = aContent.length <= bContent.length ? aContent : bContent;
    final longer = aContent.length > bContent.length ? aContent : bContent;

    if (shorter.length >= 80 && longer.contains(shorter)) {
      return true;
    }

    final aWords =
        aContent.split(RegExp(r'\s+')).where((w) => w.length > 2).toSet();
    final bWords =
        bContent.split(RegExp(r'\s+')).where((w) => w.length > 2).toSet();

    if (aWords.isEmpty || bWords.isEmpty) {
      return false;
    }

    final smaller = aWords.length <= bWords.length ? aWords : bWords;
    final larger = aWords.length > bWords.length ? aWords : bWords;
    final overlap = smaller.where(larger.contains).length;
    final similarity = overlap / smaller.length;

    return similarity >= 0.92;
  }

  static bool needsOwnerReviewAgainst(
      WorshipSong incoming, WorshipSong existing) {
    final sameTitle =
        canonicalTitle(incoming.title) == canonicalTitle(existing.title);
    if (!sameTitle) return false;

    if (hasSameTitleDifferentArtist(incoming, existing)) {
      return true;
    }

    if (hasSameTitleAndArtist(incoming, existing) &&
        !isSameArrangement(incoming, existing)) {
      return true;
    }

    return false;
  }

  static Map<String, List<WorshipSong>> groupByArtist(List<WorshipSong> songs) {
    final groups = <String, List<WorshipSong>>{};
    for (final song in songs) {
      final name =
          song.artist.trim().isEmpty ? 'Unknown Ministry' : song.artist.trim();
      groups.putIfAbsent(name, () => <WorshipSong>[]).add(song);
    }
    for (final entry in groups.entries) {
      entry.value.sort(
          (a, b) => canonicalTitle(a.title).compareTo(canonicalTitle(b.title)));
    }
    return groups;
  }
}
