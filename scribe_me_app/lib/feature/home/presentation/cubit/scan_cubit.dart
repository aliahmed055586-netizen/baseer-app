import 'dart:async';
import 'dart:io';

import 'package:equatable/equatable.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:image_picker/image_picker.dart';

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
    bool? reading,
    String? summary,
    bool? summaryActive,
    bool clearFailure = false,
  }) =>
      ScanState(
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
        pageTexts.length,
        pageIndex,
        reading,
        summary,
        summaryActive,
      ];
}

enum ScanPhase { idle, picking, uploading, processing, ready, failed }

/// Smart Scan: pick or share-in a PDF/PPTX, simulate the extraction pipeline,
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
    final result = await _documents.history();
    result.fold(
      (failure) => emit(state.copyWith(failure: failure)),
      (files) => emit(state.copyWith(recent: files.take(20).toList())),
    );
  }

  /// Picks a document with the platform file picker; `type` decides the endpoint.
  Future<void> pickAndUpload(ScannedFileType type) async {
    emit(state.copyWith(phase: ScanPhase.picking, clearFailure: true));
    FilePickerResult? picked;
    try {
      picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: type == ScannedFileType.pdf ? ['pdf'] : ['ppt', 'pptx'],
        withData: false,
      );
    } on Object catch (e) {
      emit(state.copyWith(
        phase: ScanPhase.failed,
        failure: ServerFailure('File picker unavailable: $e'),
      ));
      return;
    }
    if (picked == null || picked.files.isEmpty) {
      emit(state.copyWith(phase: ScanPhase.idle));
      return;
    }
    final path = picked.files.single.path;
    if (path == null) {
      emit(state.copyWith(
        phase: ScanPhase.failed,
        failure: const ValidationFailure('Could not read the selected file'),
      ));
      return;
    }
    await upload(path, type);
  }

  /// Direct upload used by the share-intent ingest path as well.
  Future<void> upload(String path, ScannedFileType type) async {
    final size = await _sizeOf(path);
    if (size > 25 * 1024 * 1024) {
      emit(state.copyWith(
        phase: ScanPhase.failed,
        failure: const ValidationFailure('file_too_large', code: 'FILE_TOO_LARGE'),
      ));
      return;
    }
    emit(state.copyWith(
      uploading: true,
      progress: 0,
      phase: ScanPhase.uploading,
      clearFailure: true,
    ));
    final result = await _documents.upload(
      filePath: path,
      type: type,
      onProgress: (value) => emit(state.copyWith(progress: value * 0.9)),
    );
    result.fold(
      (failure) => emit(state.copyWith(uploading: false, phase: ScanPhase.failed, failure: failure)),
      (file) {
        AppLogger.instance.log('scan', 'uploaded ${file.name} (${file.pages} pages)');
        emit(state.copyWith(
          uploading: false,
          progress: 1,
          activeFile: file,
          phase: ScanPhase.ready,
          recent: [file, ...state.recent.where((f) => f.id != file.id)],
        ));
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
    emit(state.copyWith(phase: ScanPhase.processing, progress: 0.1));
    final outcome = await _extraction.extract(
      filePath: filePath,
      backendText: backendText,
      onProgress: (done, total) => emit(state.copyWith(
        progress: total == 0 ? 0.5 : 0.1 + 0.9 * (done / total),
      )),
    );
    if (isClosed) return;
    if (!outcome.hasText) {
      AppLogger.instance.log('scan', 'no text obtained (${outcome.problem})');
      emit(state.copyWith(
        phase: ScanPhase.failed,
        failure: const ServerFailure('document_unreadable'),
        progress: 0,
      ));
      return;
    }
    AppLogger.instance.log(
      'scan',
      'text ready via ${outcome.method.name} (${outcome.text.length} chars, '
          '${outcome.pageTexts.length} pages)',
    );
    emit(state.copyWith(
      phase: ScanPhase.ready,
      progress: 1,
      extractedText: outcome.text,
      extractionMethod: outcome.method,
      pageTexts: outcome.pageTexts,
      pageIndex: 0,
    ));
    // The document just became readable: say so, and say what can be done with
    // it. This is the single most valuable announcement in the app for a blind
    // user, who cannot see that anything loaded at all.
    await _voice.announceOptions(
      documentOptions,
      heading: 'الملف اتحمل خلاص، فيه ${outcome.pageTexts.length} صفحة.',
    );
  }

  /// Snap & Scribe / gallery: read the text in the picture with the vision model.
  ///
  /// Deliberately *not* the document pipeline: an image has no text layer, so the
  /// only thing that can read it is the vision model.
  Future<void> scanImage(String path) async {
    emit(state.copyWith(
      uploading: false,
      progress: 0.15,
      phase: ScanPhase.processing,
      clearFailure: true,
    ));
    try {
      final raw = await File(path).readAsBytes();
      emit(state.copyWith(progress: 0.4));
      final outcome = await _extraction.extractImage(raw);
      if (isClosed) return;
      if (!outcome.hasText) {
        AppLogger.instance.log('scan', 'image unreadable (${outcome.problem})');
        emit(state.copyWith(
          phase: ScanPhase.failed,
          failure: const ServerFailure('image_unreadable'),
          progress: 0,
        ));
        _speak('مش قادر أقرا أي نص في الصورة دي.');
        return;
      }
      emit(state.copyWith(
        phase: ScanPhase.ready,
        progress: 1,
        extractedText: outcome.text,
        extractionMethod: outcome.method,
        pageTexts: outcome.pageTexts,
        pageIndex: 0,
      ));
      // Speak the text, then the available actions.
      _speak(outcome.text);
      unawaited(_voice.announceOptions(
        documentOptions,
        heading: 'قريت الصورة خلاص.',
      ));
    } on Object catch (e) {
      AppLogger.instance.log('scan', 'image scan failed: $e');
      if (isClosed) return;
      emit(state.copyWith(
        phase: ScanPhase.failed,
        failure: ServerFailure('image_unreadable: $e'),
      ));
    }
  }

  // ------------------------------------------------------------------ reading
  /// Reads the current page (or the whole text when there is only one) aloud.
  Future<void> readAloud({int? pageIndex}) async {
    // Reading the pages means the summary is no longer the active text.
    if (state.summaryActive) emit(state.copyWith(summaryActive: false));
    final pages = state.pageTexts.where((p) => p.trim().isNotEmpty).toList();
    final text = pages.isEmpty ? state.extractedText : null;
    final index = pageIndex ?? state.pageIndex;
    final current = pages.isEmpty
        ? text
        : (index >= 0 && index < pages.length ? pages[index] : pages.first);
    if (current == null || current.trim().isEmpty) {
      _speak('لا يوجد نص مقروء.');
      return;
    }
    emit(state.copyWith(reading: true, pageIndex: index));
    AppLogger.instance.log('scan', 'reading aloud page ${index + 1} (${current.length} chars)');
    await _tts.speak(current, localeCode: readingLocale);
    if (isClosed) return;
    emit(state.copyWith(reading: false));
  }

  /// Stops the reading immediately — the same contract as barge-in in Live Assist.
  Future<void> stopReading() async {
    try {
      await _tts.stop();
    } on Object catch (e) {
      AppLogger.instance.log('scan', 'stop reading failed: $e');
    }
    if (!isClosed) emit(state.copyWith(reading: false));
    AppLogger.instance.log('scan', 'reading stopped');
  }

  Future<void> nextPage() => _movePage(1);
  Future<void> previousPage() => _movePage(-1);

  Future<void> _movePage(int delta) async {
    if (state.summaryActive) emit(state.copyWith(summaryActive: false));
    final pages = state.pageTexts;
    if (pages.isEmpty) return;
    final target = (state.pageIndex + delta).clamp(0, pages.length - 1);
    if (target == state.pageIndex) return;
    await stopReading();
    emit(state.copyWith(pageIndex: target));
    AppLogger.instance.log('scan', 'page ${target + 1}/${pages.length}');
    await readAloud(pageIndex: target);
  }

  /// Free-form spoken question about the loaded document, answered by the active
  /// cloud model from the extracted text (Gemini, or NVIDIA NIM when selected).
  Future<void> answerAboutDocument(String question) async {
    if (state.extractedText.trim().isEmpty) {
      await _voice.announce('مفيش ملف مفتوح. ارفع ملف الأول وبعدين اسألني.');
      return;
    }
    await _voice.announce('ثانية واحدة بدور في الملف...');
    final answer = await _extraction.answerDocument(
      context: state.extractedText,
      question: question,
    );
    if (isClosed) return;
    if (answer == null || answer.trim().isEmpty) {
      await _voice.announce('مش قادر أجيب إجابة من الملف دلوقتي. جرب تاني.');
      return;
    }
    AppLogger.instance.log('scan', 'document answer (${answer.length} chars)');
    await _voice.announce(answer);
  }

  /// "اقرأ": speak what the user is looking at, right now.
  ///
  /// Three cases, in the order a user means them:
  ///  * a summary is on screen and active → read the summary (that is what "اقرأ"
  ///    means right after "لخّص");
  ///  * text is loaded → read the current page;
  ///  * nothing extracted yet → say so, extract, then read, rather than answering
  ///    "no text" to a request the app can fulfil a second later.
  Future<void> readCurrentPageAloud() async {
    if (state.summaryActive && (state.summary?.trim().isNotEmpty ?? false)) {
      await _voice.announce(state.summary!, force: true);
      if (!isClosed) emit(state.copyWith(reading: true));
      return;
    }
    if (state.extractedText.trim().isEmpty) {
      final path = _activePath;
      if (state.activeFile == null || path == null) {
        await _voice.announce('مفيش ملف مفتوح. ارفع ملف الأول وأنا أقراه لك.');
        return;
      }
      await _voice.announce('ثانية واحدة بقرألك الصفحة...');
      await _extractDocument(path, state.activeFile?.extractedText ?? '');
      if (isClosed) return;
      if (state.extractedText.trim().isEmpty) {
        await _voice.announce('مش قادر أقرا الملف ده دلوقتي. جرب تاني.');
        return;
      }
    }
    await readAloud();
  }

  /// Jump to a page the user asked for by number (1-based) and read it.
  ///
  /// Clamped rather than rejected: "روح الصفحة العاشرة" on a three-page document
  /// should read the last page, not answer with an error.
  Future<void> goToPage(int page) async {
    final pages = state.pageTexts.where((p) => p.trim().isNotEmpty).toList();
    if (pages.isEmpty) {
      await _voice.announce('مفيش ملف مفتوح. ارفع ملف الأول.');
      return;
    }
    final zeroBased = (page - 1).clamp(0, pages.length - 1);
    await stopReading();
    emit(state.copyWith(pageIndex: zeroBased));
    AppLogger.instance.log('scan', 'jump to page ${zeroBased + 1}/${pages.length}');
    await readAloud(pageIndex: zeroBased);
  }

  /// AI summary of the loaded document, spoken.
  Future<void> summarizeDocument() async {
    if (state.extractedText.trim().isEmpty) {
      await _voice.announce('مفيش ملف مفتوح. ارفع ملف الأول وبعدين قوللي لخّص.');
      return;
    }
    await _voice.announce('ثانية واحدة بلخصلك الملف...');
    final summary = await _extraction.summarizeDocument(context: state.extractedText);
    if (isClosed) return;
    if (summary == null || summary.trim().isEmpty) {
      await _voice.announce('مش قادر ألخص الملف دلوقتي. جرب تاني.');
      return;
    }
    AppLogger.instance.log('scan', 'summary (${summary.length} chars)');
    // On screen AND spoken: the summary stays available for a later "اقرأ", and the
    // user hears the whole thing without having to ask twice.
    emit(state.copyWith(summary: summary, summaryActive: true));
    await _voice.announce(summary);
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
    final picker = ImagePicker();
    try {
      final shot = await picker.pickImage(
        source: fromCamera ? ImageSource.camera : ImageSource.gallery,
        imageQuality: 92,
      );
      if (shot == null) {
        emit(state.copyWith(phase: ScanPhase.idle));
        return;
      }
      await scanImage(shot.path);
    } on Object catch (e) {
      emit(state.copyWith(
        phase: ScanPhase.failed,
        failure: ServerFailure('Camera unavailable: $e'),
      ));
    }
  }

  Future<void> deleteFile(String id) async {
    final result = await _documents.deleteFiles([id]);
    result.fold(
      (failure) => emit(state.copyWith(failure: failure)),
      (_) => emit(state.copyWith(recent: state.recent.where((f) => f.id != id).toList())),
    );
  }

  void clearActive() => emit(state.copyWith(phase: ScanPhase.idle, progress: 0));

  void reportFailure(Failure failure) =>
      emit(state.copyWith(phase: ScanPhase.failed, uploading: false, failure: failure));

  Future<int> _sizeOf(String path) async {
    try {
      return await File(path).length();
    } on Object catch (_) {
      return 0;
    }
  }
}
