import 'dart:async';
import 'dart:io';

enum AnalyzerAutoModeChoice {
  best,
  server,
  offline,
  manual,
}

class AnalyzerAutoModeReport {
  const AnalyzerAutoModeReport({
    required this.choice,
    required this.serverAvailable,
    required this.offlineAvailable,
    required this.message,
    required this.loadingText,
    required this.learningSampleCount,
  });

  final AnalyzerAutoModeChoice choice;
  final bool serverAvailable;
  final bool offlineAvailable;
  final String message;
  final String loadingText;
  final int learningSampleCount;

  bool get canAnalyze => choice != AnalyzerAutoModeChoice.manual;
}

class AnalyzerAutoModeService {
  const AnalyzerAutoModeService();

  Future<AnalyzerAutoModeReport> inspect({
    required String baseUrl,
    required bool isAndroid,
    required int learningSampleCount,
    Duration timeout = const Duration(seconds: 2),
  }) async {
    final serverAvailable = await _canReachServer(
      baseUrl: baseUrl,
      timeout: timeout,
    );
    final offlineAvailable = isAndroid;

    if (serverAvailable && offlineAvailable) {
      return AnalyzerAutoModeReport(
        choice: AnalyzerAutoModeChoice.best,
        serverAvailable: true,
        offlineAvailable: true,
        learningSampleCount: learningSampleCount,
        loadingText: 'Running server + offline analyzer consensus...',
        message: 'Server + Offline ready${_learningText(learningSampleCount)}',
      );
    }

    if (serverAvailable) {
      return AnalyzerAutoModeReport(
        choice: AnalyzerAutoModeChoice.server,
        serverAvailable: true,
        offlineAvailable: false,
        learningSampleCount: learningSampleCount,
        loadingText: 'Running server analyzer...',
        message: 'Server analyzer ready${_learningText(learningSampleCount)}',
      );
    }

    if (offlineAvailable) {
      return AnalyzerAutoModeReport(
        choice: AnalyzerAutoModeChoice.offline,
        serverAvailable: false,
        offlineAvailable: true,
        learningSampleCount: learningSampleCount,
        loadingText: 'Running offline analyzer on this phone...',
        message: 'Offline analyzer ready${_learningText(learningSampleCount)}',
      );
    }

    return AnalyzerAutoModeReport(
      choice: AnalyzerAutoModeChoice.manual,
      serverAvailable: false,
      offlineAvailable: false,
      learningSampleCount: learningSampleCount,
      loadingText: 'No analyzer available.',
      message:
          'No analyzer is available. Start the local/cloud analyzer server, or run on Android for offline analysis.',
    );
  }

  Future<bool> _canReachServer({
    required String baseUrl,
    required Duration timeout,
  }) async {
    final cleanBase = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (cleanBase.isEmpty) return false;

    final healthUri = Uri.tryParse('$cleanBase/health');
    if (healthUri == null || !healthUri.hasScheme) return false;

    final client = HttpClient()..connectionTimeout = timeout;

    try {
      final request = await client.getUrl(healthUri).timeout(timeout);
      final response = await request.close().timeout(timeout);
      await response.drain<void>().timeout(timeout);
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  static String _learningText(int count) {
    if (count <= 0) return '';
    return ' • $count learning sample(s) available';
  }
}
