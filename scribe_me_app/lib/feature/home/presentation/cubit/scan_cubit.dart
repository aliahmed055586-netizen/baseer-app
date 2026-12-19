import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart' show CancelToken;

import 'package:equatable/equatable.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/config/app_config.dart';
import '../../../../core/error/failures.dart';
import '../../../../core/models/document_models.dart';
import '../../../../core/services/app_logger.dart';
import '../../../../core/services/document_extraction_service.dart';
import '../../../../core/services/tts_service.dart';
import '../../../../data/repositories/document_repository.dart';
import '../../../../core/services/voice_ui_service.dart';

class ScanState extends Equatable {
  const ScanState({
    this.uploading = false,
    this.progress = 0,
    this.activeFile,
    this.recent = const [],
    this.failure,
    this.phase = ScanPhase.idle,
    this.extractedText = '',
    this.extractionMethod,
    this.pageTexts = const [],
    this.pageIndex = 0,
    this.working = false,
    this.chat = const [],
    this.name = '',
    this.reading = false,
    this.summary,
    this.summaryActive = false,
  });

  final bool uploading;
  final double progress;
  final ScannedFile? activeFile;
  final List<ScannedFile> recent;
  final Failure? failure;
  final ScanPhase phase;

  /// Text actually obtained for the active document — from the backend when it was
  /// trustworthy, otherwise from rendered pages read by the vision model.
  final String extractedText;
  final ExtractionMethod? extractionMethod;

  /// Per-page text, for the page-by-page reader.
  final List<String> pageTexts;
  final int pageIndex;

  /// True while the text is being read aloud.
  final bool reading;
  final bool working;
  final List<String> chat;
  final String name;
  bool get needsOcr =>
      name.toLowerCase().endsWith('.pdf') &&
      pageTexts.any((p) => p.trim().isEmpty);

  /// The AI summary of the loaded document, kept so the screen can show it and so
  /// "اقرأ" reads the summary the user just asked for rather than the raw pages.
  final String? summary;

  /// True while the summary — not the page text — is the active reading target.
  final bool summaryActive;

  ScanState copyWith({
    bool? uploading,
    double? progress,
    ScannedFile? activeFile,
    List<ScannedFile>? recent,
    Failure? failure,
    ScanPhase? phase,
    String? extractedText,
    ExtractionMethod? extractionMethod,
    List<String>? pageTexts,
    int? pageIndex,
    bool? working,
    List<String>? chat,
    String? name,
    bool? reading,
    String? summary,
    bool? summaryActive,
    bool clearFailure = false,
  }) => ScanState(
    uploading: uploading ?? this.uploading,
    progress: progress ?? this.progress,
    activeFile: activeFile ?? this.activeFile,
    recent: recent ?? this.recent,
    failure: clearFailure ? null : (failure ?? this.failure),
    phase: phase ?? this.phase,
    extractedText: extractedText ?? this.extractedText,
    extractionMethod: extractionMethod ?? this.extractionMethod,
    pageTexts: pageTexts ?? this.pageTexts,
    pageIndex: pageIndex ?? this.pageIndex,
    working: working ?? this.working,
    chat: chat ?? this.chat,
    name: name ?? this.name,
    reading: reading ?? this.reading,
    summary: summary ?? this.summary,
    summaryActive: summaryActive ?? this.summaryActive,
  );

  @override
  List<Object?> get props => [
    uploading,
    progress,
    activeFile,
    recent,
    failure,
    phase,
    extractedText,
    extractionMethod,
    pageTexts,
    working,
    chat,
    name,
    pageIndex,
    reading,
    summary,
    summaryActive,
  ];
}

enum ScanPhase { idle, picking, uploading, processing, ready, failed }

/// Smart Scan: pick or share-in a PDF/PPTX, validate the extraction pipeline,
/// then hand the document to the chat. Mirrors the studied flow:
/// upload → extract text → summarise → ask AI → export DOCX.
class ScanCubit extends Cubit<ScanState> {
  ScanCubit(this._documents, this._extraction, this._tts, this._voice)
    : super(const ScanState());

  final DocumentRepository _documents;
  final DocumentExtractionService _extraction;
  final TtsService _tts;
  final VoiceUiService _voice;

  /// Where the loaded document came from. Kept so a spoken "اقرأ" can extract the
  /// text on demand when the document was loaded before extraction finished.
  String? _activePath;
  int _generation = 0;
  bool _current(int id) => !isClosed && id == _generation;

  void clearSession() {
    _generation++;
    if (state.reading || state.working) unawaited(_tts.stop());
    _interrupt();
    _prepared = false;
    _activePath = null;
    emit(const ScanState());
  }

  int _begin() {
    _interrupt();
    _prepared = false;
    _activePath = null;
    final id = ++_generation;
    if (state.reading || state.working) unawaited(_tts.stop());
    emit(ScanState(recent: state.recent));
    return id;
  }

  /// The actions a user can take on a loaded document. Spoken the moment the
  /// document becomes readable, so nobody has to explore to find them.
  static const List<String> documentOptions = [
    'اقرأ المستند',
    'التلخيص',
    'الصفحة التالية',
    'الصفحة السابقة',
    'اسأل أي سؤال عن المحتوى',
  ];

  /// Documents are read aloud in Arabic, like Live Assist — the spoken channel is
  /// the accessible one. The picker can still be changed from Settings.
  static const String readingLocale = 'ar';

  Future<void> loadRecent() async {
    if (AppConfig.localMedia) return;
    final id = _generation;
    final result = await _documents.history();
    if (!_current(id)) return;
    result.fold(
      (failure) => emit(state.copyWith(failure: failure)),
      (files) => emit(state.copyWith(recent: files.take(20).toList())),
    );
  }

  /// Picks a document with the platform file picker; `type` decides the endpoint.
  Future<void> pickAndUpload(ScannedFileType type) async {
    final id = _generation;
    emit(state.copyWith(phase: ScanPhase.picking, clearFailure: true));
    FilePickerResult? picked;
    try {
      picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: type == ScannedFileType.pdf
            ? ['pdf', if (AppConfig.localMedia) 'txt']
            : ['ppt', 'pptx'],
        withData: false,
      );
    } on Object catch (e) {
      emit(
        state.copyWith(
          phase: ScanPhase.failed,
          failure: ServerFailure('File picker unavailable: $e'),
        ),
      );
      return;
    }
    if (!_current(id)) return;
    if (picked == null || picked.files.isEmpty) {
      emit(state.copyWith(phase: ScanPhase.idle));
      return;
    }
    final path = picked.files.single.path;
    if (path == null) {
      emit(
        state.copyWith(
          phase: ScanPhase.failed,
          failure: const ValidationFailure('Could not read the selected file'),
        ),
      );
      return;
    }
    await upload(path, type);
  }

  /// Direct upload used by the share-intent ingest path as well.
  Future<void> upload(String path, ScannedFileType type) async {
    final id = _begin();
    final size = await _sizeOf(path);
    if (!_current(id)) return;
    if (size >
        (path.toLowerCase().endsWith('.txt')
                ? 6
                : AppConfig.localMedia
                ? 128
                : 25) *
            1024 *
            1024) {
      emit(
        state.copyWith(
          phase: ScanPhase.failed,
          failure: const ValidationFailure(
            'file_too_large',
            code: 'FILE_TOO_LARGE',
          ),
        ),
      );
      return;
    }
    emit(
      state.copyWith(
        uploading: true,
        progress: 0,
        phase: ScanPhase.uploading,
        clearFailure: true,
      ),
    );
    if (AppConfig.localMedia && type == ScannedFileType.pdf) {
      await _extractDocument(path, '');
      return;
    }
    final result = await _documents.upload(
      filePath: path,
      type: type,
      onProgress: (value) {
        if (_current(id)) emit(state.copyWith(progress: value * 0.9));
      },
    );
    if (!_current(id)) return;
    result.fold(
      (failure) => emit(
        state.copyWith(
          uploading: false,
          phase: ScanPhase.failed,
          failure: failure,
        ),
      ),
      (file) {
        AppLogger.instance.log(
          'scan',
          'uploaded ${file.name} (${file.pages} pages)',
        );
        emit(
          state.copyWith(
            uploading: false,
            progress: 1,
            activeFile: file,
            phase: ScanPhase.processing,
            recent: [file, ...state.recent.where((f) => f.id != file.id)],
          ),
        );
        // The backend's text is only a starting point: if it is empty, garbled or
        // reversed, the document is read from rendered pages instead.
        unawaited(_extractDocument(path, file.extractedText));
      },
    );
  }

  /// Verifies the extracted text and falls back to rendering pages + vision OCR.
  Future<void> _extractDocument(String filePath, String backendText) async {
    // Remembered so a spoken "اقرأ" can extract on demand.
    _activePath = filePath;
    final id = _generation;
    emit(
      state.copyWith(
        phase: ScanPhase.processing,
        uploading: false,
        progress: 0.1,
      ),
    );
    final ExtractionOutcome outcome;
    try {
      outcome = await _extraction.extract(
        filePath: filePath,
        backendText: backendText,
        onProgress: (done, total) {
          if (_current(id))
            emit(
              state.copyWith(
                progress: total == 0 ? 0.5 : 0.1 + 0.9 * (done / total),
              ),
            );
        },
      );
    } on Object {
      if (_current(id))
        reportFailure(const ServerFailure('تعذر قراءة المستند.'));
      return;
    }
    if (!_current(id)) return;
    if (!outcome.hasText &&
        (outcome.pageTexts.isEmpty ||
            filePath.toLowerCase().endsWith('.txt'))) {
      AppLogger.instance.log('scan', 'no text obtained (${outcome.problem})');
      emit(
        state.copyWith(
          phase: ScanPhase.failed,
          failure: const ServerFailure('تعذر استخراج نص من المستند.'),
          progress: 0,
        ),
      );
      return;
    }
    AppLogger.instance.log(
      'scan',
      'text ready via ${outcome.method.name} (${outcome.text.length} chars, '
          '${outcome.pageTexts.length} pages)',
    );
    emit(
      state.copyWith(
        phase: ScanPhase.ready,
        progress: 1,
        extractedText: outcome.text,
        extractionMethod: outcome.method,
        name: File(filePath).uri.pathSegments.last,
        pageTexts: outcome.pageTexts,
        pageIndex: 0,
      ),
    );
    // The document just became readable: say so, and say what can be done with
    // it. This is the single most valuable announcement in the app for a blind
    // user, who cannot see that anything loaded at all.
    await _voice.announceOptions(
      documentOptions,
      heading:
          'الملف اتحمل خلاص. ${outcome.pageTexts.length} صفحة. '
          '${state.needsOcr ? "الصفحات المصورة بتتقري عند الطلب. قول جهز الكتاب كامل لتحليلها أونلاين." : ""}',
    );
  }

  /// Snap & Scribe / gallery: read the text in the picture with the vision model.
  ///
  /// Deliberately *not* the document pipeline: an image has no text layer, so the
  /// only thing that can read it is the vision model.
  Future<void> scanImage(String path) async {
    final id = _begin();
    emit(
      state.copyWith(
        uploading: false,
        progress: 0.15,
        phase: ScanPhase.processing,
        clearFailure: true,
      ),
    );
    try {
      final raw = await File(path).readAsBytes();
      if (!_current(id)) return;
      emit(state.copyWith(progress: 0.4));
      final outcome = await _extraction.extractImage(raw);
      if (!_current(id)) return;
      if (!outcome.hasText) {
        AppLogger.instance.log('scan', 'image unreadable (${outcome.problem})');
        emit(
          state.copyWith(
            phase: ScanPhase.failed,
            failure: const ServerFailure('image_unreadable'),
            progress: 0,
          ),
        );
        _speak('مش قادر أقرا أي نص في الصورة دي.');
        return;
      }
      emit(
        state.copyWith(
          phase: ScanPhase.ready,
          progress: 1,
          extractedText: outcome.text,
          extractionMethod: outcome.method,
          pageTexts: outcome.pageTexts,
          pageIndex: 0,
        ),
      );
      // Speak the text, then the available actions.
      await readAloud();
    } on Object catch (e) {
      AppLogger.instance.log('scan', 'image scan failed: $e');
      if (!_current(id)) return;
      emit(
        state.copyWith(
          phase: ScanPhase.failed,
          failure: ServerFailure('image_unreadable: $e'),
        ),
      );
    }
  }

  // ------------------------------------------------------------------ reading
  int _turn = 0;
  CancelToken? _token;
  bool _prepared = false;
  int _interrupt() {
    _token?.cancel();
    _token = null;
    return ++_turn;
  }

  bool _valid(int turn) => !isClosed && turn == _turn;

  Future<void> readAloud({int? pageIndex}) async {
    if (state.pageTexts.isEmpty) {
      await _voice.announce('مفيش ملف مفتوح.');
      return;
    }
    final index = pageIndex ?? state.pageIndex;
    if (index < 0 || index >= state.pageTexts.length) {
      await _voice.announce(
        'الملف فيه ${state.pageTexts.length} صفحة. رقم الصفحة مش موجود.',
      );
      return;
    }
    final turn = _interrupt();
    emit(
      state.copyWith(
        reading: true,
        working: false,
        summaryActive: false,
        pageIndex: index,
      ),
    );
    try {
      await _tts.stop();
      if (!_valid(turn)) return;
      var text = state.pageTexts[index];
      final path = _activePath;
      if (text.isEmpty && path != null) {
        final token = CancelToken();
        _token = token;
        text = await _extraction.pageAt(path, index, cancelToken: token) ?? '';
        if (!_valid(turn)) return;
        if (text.isNotEmpty) {
          final pages = [...state.pageTexts]..[index] = text;
          emit(
            state.copyWith(pageTexts: pages, extractedText: pages.join('\n\n')),
          );
        }
      }
      final line = text.trim().isEmpty
          ? 'الصفحة ${index + 1} فاضية أو مش قادر أقراها.'
          : state.pageTexts.length == 1
          ? text
          : 'صفحة ${index + 1}. $text';
      await _tts.speak(line, localeCode: readingLocale);
    } finally {
      if (_valid(turn)) emit(state.copyWith(reading: false));
    }
  }

  Future<void> stopReading() async {
    _interrupt();
    if (!isClosed) emit(state.copyWith(reading: false, working: false));
    await _tts.stop();
  }

  Future<void> nextPage() => goToPage(state.pageIndex + 2);
  Future<void> previousPage() => goToPage(state.pageIndex);
  Future<void> goToPage(int page) => readAloud(pageIndex: page - 1);

  /// Reading an individual scan never starts a whole-book upload. Preparation
  /// is explicit and cancellable. Preserve completed pages even on interruption.
  Future<void> prepareBook() async {
    final path = _activePath;
    if (path == null || !state.needsOcr || state.working) return;
    if (!_extraction.connected) {
      await _voice.announce('قراءة الصفحات المصورة محتاجة خدمة رؤية متصلة.');
      return;
    }
    final turn = _interrupt();
    final pages = [...state.pageTexts];
    final token = CancelToken();
    _token = token;
    emit(state.copyWith(working: true, reading: false, progress: 0));
    try {
      await _voice.announce('بجهز الصفحات المصورة. تقدر تقول توقف في أي وقت.');
      int misses = 0;
      for (int i = 0; i < pages.length; i++) {
        if (!_valid(turn)) return;
        if (pages[i].trim().isNotEmpty) continue;
        final text = await _extraction.pageAt(path, i, cancelToken: token);
        if (!_valid(turn)) return;
        pages[i] = text ?? '';
        misses = pages[i].isEmpty ? misses + 1 : 0;
        emit(
          state.copyWith(
            pageTexts: List<String>.of(pages),
            progress: (i + 1) / pages.length,
          ),
        );
        if (misses >= 5 && i + 1 < pages.length) {
          await _voice.announce(
            'خمس صفحات ورا بعض مفيهاش نص مقروء. وقفت التجهيز عشان أوفر الباقة.',
          );
          return;
        }
      }
      if (!_valid(turn)) return;
      _prepared = true;
      final missing = pages.where((p) => p.trim().isEmpty).length;
      emit(state.copyWith(extractedText: pages.join('\n\n'), progress: 1));
      await _voice.announce(
        'خلصت التجهيز. قريت ${pages.length - missing} من ${pages.length} صفحة.',
      );
    } finally {
      if (_valid(turn)) emit(state.copyWith(working: false));
    }
  }

  Future<void> answerAboutDocument(String question) =>
      _analyze(question.trim());
  Future<void> summarizeDocument() => _analyze(null);

  Future<void> _analyze(String? question) async {
    if (state.working || question == '') return;
    final pages = state.pageTexts;
    if (pages.isEmpty) {
      await _voice.announce('مفيش ملف مفتوح. ارفع ملف الأول.');
      return;
    }
    final missing = pages.where((p) => p.trim().isEmpty).length;
    if (missing > 0 && !_prepared && state.needsOcr) {
      await _voice.announce(
        'فيه $missing صفحة محتاجة قراءة. قول جهز الكتاب كامل لو موافق تبعت الصفحات دي لخدمة الرؤية.',
      );
      return;
    }
    if (missing == pages.length) {
      await _voice.announce('مافيش نص مقروء في الملف.');
      return;
    }
    final turn = _interrupt();
    final token = CancelToken();
    _token = token;
    emit(state.copyWith(working: true, reading: false, progress: 0));
    try {
      await _voice.announce(
        question == null ? 'ثانية واحدة بلخصلك الملف...' : 'بدور في الملف...',
      );
      if (!_valid(turn)) return;
      final text = StringBuffer();
      for (int i = 0; i < pages.length; i++) {
        if (pages[i].trim().isNotEmpty)
          text.writeln('[صفحة ${i + 1}]\n${pages[i]}');
      }
      final history = state.chat.reversed.take(2).toList().reversed.join('\n');
      final query = question == null
          ? null
          : history.isEmpty
          ? question
          : 'للتوضيح فقط، الحوار السابق مش مصدر: ${history.length > 3000 ? history.substring(history.length - 3000) : history}\nالسؤال الحالي: $question';
      final result = await _extraction.analyzeBook(
        text.toString(),
        query,
        token,
      );
      if (!_valid(turn)) return;
      if (result == null || result.trim().isEmpty) {
        await _voice.announce(
          'تعذر تحليل الملف كله. راجع الاتصال وخدمة الرؤية.',
        );
        return;
      }
      final answer = missing == 0
          ? result
          : 'الإجابة من الصفحات المقروءة بس. $missing صفحة فاضية أو مش مقروءة. $result';
      if (question == null) {
        emit(state.copyWith(summary: answer, summaryActive: true));
      } else {
        emit(
          state.copyWith(
            chat: [
              ...state.chat.skip(state.chat.length > 9 ? 1 : 0),
              '$question\n$answer',
            ],
          ),
        );
      }
      emit(state.copyWith(working: false, reading: true));
      await _voice.announce(answer, force: true);
    } finally {
      if (_valid(turn)) emit(state.copyWith(working: false, reading: false));
    }
  }

  Future<void> readCurrentPageAloud() async {
    if (state.summaryActive && state.summary != null) {
      final turn = _interrupt();
      emit(state.copyWith(reading: true, working: false));
      await _voice.announce(state.summary!, force: true);
      if (_valid(turn)) emit(state.copyWith(reading: false));
      return;
    }
    if (state.phase == ScanPhase.processing || state.uploading) {
      await _voice.announce('لسه بقرأ الملف.');
      return;
    }
    await readAloud();
  }

  @override
  Future<void> close() {
    _interrupt();
    _generation++;
    return super.close();
  }

  /// Starting a pick knows it may take a while, and a blind user needs to be told
  /// that something is happening.
  Future<void> announcePick({required bool image}) => _voice.announce(
    image ? 'اختر صورة من المعرض أو الكاميرا' : 'اختر ملف PDF أو مستنداً',
  );

  /// Speaks a short line; failures are logged, never thrown into the UI thread.
  void _speak(String text) {
    unawaited(
      _tts.speak(text, localeCode: readingLocale).catchError((Object e) {
        AppLogger.instance.log('scan', 'speak failed: $e');
        return false;
      }),
    );
  }

  /// Accepts a file shared into the app from another application.
  Future<void> ingestExternalFile(String path, {required bool isPdf}) =>
      upload(path, isPdf ? ScannedFileType.pdf : ScannedFileType.powerpoint);

  /// Camera/gallery capture of a document page also enters the PDF pipeline.
  Future<void> captureDocumentPage({required bool fromCamera}) async {
    final id = _generation;
    final picker = ImagePicker();
    try {
      final shot = await picker.pickImage(
        source: fromCamera ? ImageSource.camera : ImageSource.gallery,
        imageQuality: 92,
      );
      if (!_current(id)) return;
      if (shot == null) {
        emit(state.copyWith(phase: ScanPhase.idle));
        return;
      }
      await scanImage(shot.path);
    } on Object catch (e) {
      emit(
        state.copyWith(
          phase: ScanPhase.failed,
          failure: ServerFailure('Camera unavailable: $e'),
        ),
      );
    }
  }

  Future<void> deleteFile(String id) async {
    final result = await _documents.deleteFiles([id]);
    result.fold(
      (failure) => emit(state.copyWith(failure: failure)),
      (_) => emit(
        state.copyWith(recent: state.recent.where((f) => f.id != id).toList()),
      ),
    );
  }

  void clearActive() =>
      emit(state.copyWith(phase: ScanPhase.idle, progress: 0));

  void reportFailure(Failure failure) => emit(
    state.copyWith(phase: ScanPhase.failed, uploading: false, failure: failure),
  );

  Future<int> _sizeOf(String path) async {
    try {
      return await File(path).length();
    } on Object catch (_) {
      return 0;
    }
  }
}
