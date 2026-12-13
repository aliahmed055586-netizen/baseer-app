import 'package:equatable/equatable.dart';

enum ScannedFileType { pdf, powerpoint }

enum ScanStatus { pending, uploading, processing, ready, failed }

/// A file in the Smart Scan pipeline (document → text → AI → DOCX export).
class ScannedFile extends Equatable {
  const ScannedFile({
    required this.id,
    required this.name,
    required this.type,
    required this.sizeBytes,
    this.pages = 0,
    this.status = ScanStatus.pending,
    this.progress = 0,
    this.extractedText = '',
    this.summary = '',
    this.downloadUrl,
    this.docxUrl,
    this.createdAt,
    this.error,
    this.remote = true,
  });

  final String id;
  final String name;
  final ScannedFileType type;
  final int sizeBytes;
  final int pages;
  final ScanStatus status;
  final double progress; // 0..1
  final String extractedText;
  final String summary;
  final String? downloadUrl;
  final String? docxUrl;
  final DateTime? createdAt;
  final String? error;
  final bool remote;

  bool get isPdf => type == ScannedFileType.pdf;
  String get extension => isPdf ? 'pdf' : 'pptx';

  String get sizeLabel {
    if (sizeBytes >= 1024 * 1024) {
      return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (sizeBytes >= 1024) return '${(sizeBytes / 1024).toStringAsFixed(0)} KB';
    return '$sizeBytes B';
  }

  ScannedFile copyWith({
    String? name,
    int? sizeBytes,
    int? pages,
    ScanStatus? status,
    double? progress,
    String? extractedText,
    String? summary,
    String? downloadUrl,
    String? docxUrl,
    DateTime? createdAt,
    String? error,
    bool? remote,
  }) =>
      ScannedFile(
        id: id,
        name: name ?? this.name,
        type: type,
        sizeBytes: sizeBytes ?? this.sizeBytes,
        pages: pages ?? this.pages,
        status: status ?? this.status,
        progress: progress ?? this.progress,
        extractedText: extractedText ?? this.extractedText,
        summary: summary ?? this.summary,
        downloadUrl: downloadUrl ?? this.downloadUrl,
        docxUrl: docxUrl ?? this.docxUrl,
        createdAt: createdAt ?? this.createdAt,
        error: error ?? this.error,
        remote: remote ?? this.remote,
      );

  factory ScannedFile.fromJson(Map<String, dynamic> json) => ScannedFile(
        id: (json['id'] ?? json['file_id'] ?? '').toString(),
        name: (json['name'] ?? json['file_name'] ?? 'document') as String,
        type: (json['attachment_type'] ?? json['type'] ?? 'pdf') == 'pptx'
            ? ScannedFileType.powerpoint
            : ScannedFileType.pdf,
        sizeBytes: (json['size'] ?? json['size_bytes'] ?? 0) as int,
        pages: (json['pages'] ?? 0) as int,
        status: switch (json['status']) {
          'ready' => ScanStatus.ready,
          'processing' => ScanStatus.processing,
          'failed' => ScanStatus.failed,
          'uploading' => ScanStatus.uploading,
          _ => ScanStatus.pending,
        },
        progress: ((json['progress'] ?? 1) as num).toDouble(),
        extractedText: (json['extracted_text'] ?? json['text'] ?? '') as String,
        summary: (json['summary'] ?? '') as String,
        downloadUrl: json['download_url'] as String?,
        docxUrl: json['docx_url'] as String?,
        createdAt: DateTime.tryParse((json['created_at'] ?? '') as String),
        error: json['error'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'attachment_type': isPdf ? 'pdf' : 'pptx',
        'size': sizeBytes,
        'pages': pages,
        'status': status.name,
        'progress': progress,
        'extracted_text': extractedText,
        'summary': summary,
        'download_url': downloadUrl,
        'docx_url': docxUrl,
        'created_at': createdAt?.toIso8601String(),
        'error': error,
      };

  @override
  List<Object?> get props => [id, name, type, status, progress, createdAt, downloadUrl];
}

/// Chat turn in the document-scoped AI conversation.
class ChatMessage extends Equatable {
  const ChatMessage({
    required this.id,
    required this.role,
    required this.content,
    this.createdAt,
    this.streaming = false,
    this.citations = const [],
  });

  final String id;
  final String role; // user | assistant
  final String content;
  final DateTime? createdAt;
  final bool streaming;
  final List<String> citations;

  bool get isUser => role == 'user';

  ChatMessage copyWith({String? content, bool? streaming, List<String>? citations}) =>
      ChatMessage(
        id: id,
        role: role,
        content: content ?? this.content,
        createdAt: createdAt,
        streaming: streaming ?? this.streaming,
        citations: citations ?? this.citations,
      );

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        id: (json['id'] ?? DateTime.now().microsecondsSinceEpoch.toString()).toString(),
        role: (json['role'] ?? 'assistant') as String,
        content: (json['content'] ?? json['message'] ?? '') as String,
        createdAt: DateTime.tryParse((json['created_at'] ?? '') as String) ?? DateTime.now(),
        citations: ((json['citations'] as List?) ?? const []).cast<String>(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'role': role,
        'content': content,
        'created_at': createdAt?.toIso8601String(),
        'citations': citations,
      };

  @override
  List<Object?> get props => [id, role, content, streaming];
}
