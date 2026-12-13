import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:scribe_me_app/core/models/document_models.dart';
import 'package:scribe_me_app/core/models/plan_model.dart';
import 'package:scribe_me_app/core/error/failures.dart';
import 'package:scribe_me_app/core/storage/hive_service.dart';
import 'package:scribe_me_app/core/storage/prefs_service.dart';
import 'package:scribe_me_app/data/mock/mock_backend.dart';

/// Test scratch lives on D: (project convention: nothing is written to C:).
Directory _scratchRoot() {
  for (final key in const ['TMPDIR', 'TEMP', 'TMP']) {
    final value = Platform.environment[key];
    if (value == null) continue;
    var normalised = value.replaceAll(r'\', '/');
    // Accept MSYS-style paths (`/d/x`) and map them to Windows form (`D:/x`).
    final msys = RegExp(r'^/([a-zA-Z])/').firstMatch(normalised);
    if (msys != null) {
      normalised = '${msys.group(1)!.toUpperCase()}:${normalised.substring(2)}';
    }
    if (normalised.startsWith(RegExp(r'[D-E]:'))) {
      return Directory(normalised);
    }
  }
  return Directory('D:/hermes/cache/scratch/scribeme_tests');
}

/// Exercises the local simulation end to end: the same code path every screen
/// uses when the Dev Console is on "Local functional mock".
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late PrefsService prefs;
  late MockBackend backend;

  setUp(() async {
    final root = _scratchRoot();
    if (!root.existsSync()) root.createSync(recursive: true);
    tempDir = Directory(
      '${root.path}/scribeme_test_${DateTime.now().microsecondsSinceEpoch}',
    )..createSync(recursive: true);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await PrefsService.create();
    final hive = HiveService();
    await hive.init(path: tempDir.path);
    backend = MockBackend(hive, prefs);
  });

  tearDown(() async {
    // Hive keeps box files open; close before removing the scratch directory.
    await Hive.close();
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows can hold the handle a moment longer; the scratch root is pruned by the host.
    }
  });

  test('login accepts the demo account and rejects a wrong password', () async {
    final session = await backend.login(email: MockBackend.demoEmail, password: MockBackend.demoPassword);
    expect(session.accessToken, isNotEmpty);
    expect(session.user.planType, PlanType.free);

    expect(
      () => backend.login(email: MockBackend.demoEmail, password: 'nope'),
      throwsA(isA<AuthFailure>()),
    );
  });

  test('document upload walks upload -> processing -> ready and decrements quota', () async {
    await backend.login(email: MockBackend.demoEmail, password: MockBackend.demoPassword);
    final before = (await backend.fetchProfile()).remainingFiles;

    final file = File('${tempDir.path}/quarterly_report.pdf')..writeAsStringSync('%PDF-1.4 stub');
    final phases = <ScanStatus>[];
    final scanned = await backend.uploadDocument(
      filePath: file.path,
      type: ScannedFileType.pdf,
      onProgress: (_) {},
    );
    phases.add(scanned.status);

    expect(scanned.status, ScanStatus.ready);
    expect(scanned.pages, greaterThan(0));
    expect(scanned.extractedText, contains('Key requirements'));
    expect(scanned.summary, isNotEmpty);

    final after = (await backend.fetchProfile()).remainingFiles;
    expect(after, before - 1);

    final history = await backend.fetchHistory();
    expect(history.map((f) => f.id), contains(scanned.id));
  });

  test('chat stream answers from the document and emits multiple chunks', () async {
    await backend.login(email: MockBackend.demoEmail, password: MockBackend.demoPassword);
    final file = File('${tempDir.path}/brief.pdf')..writeAsStringSync('%PDF stub');
    final doc = await backend.uploadDocument(filePath: file.path, type: ScannedFileType.pdf);
    final chatId = await backend.initializeChat(documentId: doc.id, documentText: doc.extractedText);

    final chunks = await backend.streamChat(chatId: chatId, prompt: 'What are the risks?').toList();
    expect(chunks.length, greaterThan(3), reason: 'response must stream, not arrive in one blob');
    final answer = chunks.join();
    expect(answer.toLowerCase(), contains('risk'));
  });

  test('media description produces a narration timeline after processing', () async {
    final pending = await backend.describeVideoLink(url: 'https://example.com/lecture.mp4');
    expect(pending.status, 'processing');

    final ready = await backend.fetchMediaDescription(pending.id);
    expect(ready.status, 'ready');
    expect(ready.narratedVideoUrl, isNotNull);
    expect(ready.narrationSegments, isNotEmpty);
    // segments must be ordered and inside the clip duration
    final segments = ready.narrationSegments;
    for (var i = 0; i < segments.length; i++) {
      expect(segments[i].endMs, greaterThan(segments[i].startMs));
      expect(segments[i].endMs, lessThanOrEqualTo(ready.durationSeconds * 1000));
      if (i > 0) {
        expect(segments[i].startMs, greaterThanOrEqualTo(segments[i - 1].startMs));
      }
    }
  });

  test('video link validation rejects non-http input', () async {
    expect(
      () => backend.describeVideoLink(url: 'not-a-link'),
      throwsA(isA<ValidationFailure>()),
    );
  });

  test('free plan blocks people once slots are exhausted', () async {
    final image = File('${tempDir.path}/face.jpg')..writeAsStringSync('stub');
    final profile = await backend.fetchProfile();
    for (var i = 0; i < profile.knownPeopleLimit; i++) {
      await backend.addKnownPerson(name: 'Person $i', imagePath: image.path);
    }
    expect(
      () => backend.addKnownPerson(name: 'One too many', imagePath: image.path),
      throwsA(isA<QuotaFailure>()),
    );
  });
}
