import 'package:equatable/equatable.dart';

enum MediaKind { image, video, link, multiImage }

/// Result of describe-media / video-description (Snap & Scribe).
class MediaDescription extends Equatable {
  const MediaDescription({
    required this.id,
    required this.kind,
    required this.description,
    this.title = '',
    this.followUps = const [],
    this.audioDescriptionUrl,
    this.narratedVideoUrl,
    this.durationSeconds = 0,
    this.narrationSegments = const [],
    this.status = 'ready',
    this.failedReason,
    this.expiresAt,
    this.sourcePath,
  });

  final String id;
  final MediaKind kind;
  final String description;
  final String title;
  final List<String> followUps;
  final String? audioDescriptionUrl;

  /// Audio-described (narrated) video produced from the source video.
  final String? narratedVideoUrl;
  final int durationSeconds;

  /// Spoken-time timeline used by the narrated player to show narration
  /// underneath the video while keeping A/V sync.
  final List<NarrationSegment> narrationSegments;
  final String status; // ready | processing | failed | expired
  final String? failedReason;
  final DateTime? expiresAt;
  final String? sourcePath;

  bool get isReady => status == 'ready';
  bool get isProcessing => status == 'processing';
  bool get hasNarration => (narratedVideoUrl ?? '').isNotEmpty;

  factory MediaDescription.fromJson(Map<String, dynamic> json) => MediaDescription(
        id: (json['id'] ?? json['media_id'] ?? '').toString(),
        kind: switch (json['media_type']) {
          'video' => MediaKind.video,
          'link' => MediaKind.link,
          'multi' => MediaKind.multiImage,
          _ => MediaKind.image,
        },
        description: (json['description'] ?? '') as String,
        title: (json['title'] ?? '') as String,
        followUps: ((json['follow_ups'] ?? json['prompts']) as List?)?.cast<String>() ?? const [],
        audioDescriptionUrl: json['audio_description_url'] as String?,
        narratedVideoUrl: json['audio_described_video_url'] as String?,
        durationSeconds: (json['described_video_duration_seconds'] ?? json['duration'] ?? 0) as int,
        narrationSegments: ((json['segments'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => NarrationSegment.fromJson(e.cast<String, dynamic>()))
            .toList(),
        status: (json['status'] ?? 'ready') as String,
        failedReason: json['failure_reason'] as String?,
        expiresAt: DateTime.tryParse((json['expires_at'] ?? '') as String),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'media_type': kind.name,
        'description': description,
        'title': title,
        'follow_ups': followUps,
        'audio_description_url': audioDescriptionUrl,
        'audio_described_video_url': narratedVideoUrl,
        'described_video_duration_seconds': durationSeconds,
        'segments': narrationSegments.map((s) => s.toJson()).toList(),
        'status': status,
        'failure_reason': failedReason,
        'expires_at': expiresAt?.toIso8601String(),
      };

  MediaDescription copyWith({
    String? description,
    List<String>? followUps,
    String? audioDescriptionUrl,
    String? narratedVideoUrl,
    int? durationSeconds,
    List<NarrationSegment>? narrationSegments,
    String? status,
    String? failedReason,
    DateTime? expiresAt,
  }) =>
      MediaDescription(
        id: id,
        kind: kind,
        description: description ?? this.description,
        title: title,
        followUps: followUps ?? this.followUps,
        audioDescriptionUrl: audioDescriptionUrl ?? this.audioDescriptionUrl,
        narratedVideoUrl: narratedVideoUrl ?? this.narratedVideoUrl,
        durationSeconds: durationSeconds ?? this.durationSeconds,
        narrationSegments: narrationSegments ?? this.narrationSegments,
        status: status ?? this.status,
        failedReason: failedReason ?? this.failedReason,
        expiresAt: expiresAt ?? this.expiresAt,
        sourcePath: sourcePath,
      );

  @override
  List<Object?> get props => [id, kind, description, status, narratedVideoUrl];
}

/// One narration beat: audio spoken between [startMs] and [endMs] of the video.
class NarrationSegment extends Equatable {
  const NarrationSegment({
    required this.startMs,
    required this.endMs,
    required this.text,
    this.status = 'ready',
  });

  final int startMs;
  final int endMs;
  final String text;
  final String status;

  int get durationMs => (endMs - startMs).clamp(0, 1 << 31);

  String get spokenTimeLabel {
    String fmt(int ms) {
      final totalSeconds = ms ~/ 1000;
      final m = (totalSeconds ~/ 60).toString().padLeft(2, '0');
      final s = (totalSeconds % 60).toString().padLeft(2, '0');
      return '$m:$s';
    }

    return '${fmt(startMs)} / ${fmt(endMs)}';
  }

  factory NarrationSegment.fromJson(Map<String, dynamic> json) => NarrationSegment(
        startMs: (json['start_ms'] ?? json['spoken_time_ms'] ?? 0) as int,
        endMs: (json['end_ms'] ?? 0) as int,
        text: (json['text'] ?? '') as String,
        status: (json['status'] ?? 'ready') as String,
      );

  Map<String, dynamic> toJson() => {
        'start_ms': startMs,
        'end_ms': endMs,
        'text': text,
        'status': status,
      };

  @override
  List<Object?> get props => [startMs, endMs, text];
}

/// Voice option for Live Assist (assistant/voices/).
class VoiceModel extends Equatable {
  const VoiceModel({
    required this.id,
    required this.name,
    this.gender = 'neutral',
    this.sampleUrl,
    this.language = 'en',
    this.accent = '',
  });

  final String id;
  final String name;
  final String gender;
  final String? sampleUrl;
  final String language;
  final String accent;

  factory VoiceModel.fromJson(Map<String, dynamic> json) => VoiceModel(
        id: (json['voice_id'] ?? json['id'] ?? '').toString(),
        name: (json['name'] ?? json['voice_name'] ?? '') as String,
        gender: (json['gender'] ?? 'neutral') as String,
        sampleUrl: json['sample_url'] as String?,
        language: (json['language'] ?? 'en') as String,
        accent: (json['accent'] ?? '') as String,
      );

  Map<String, dynamic> toJson() =>
      {'voice_id': id, 'name': name, 'gender': gender, 'sample_url': sampleUrl, 'language': language};

  @override
  List<Object?> get props => [id, name, language];
}

/// Known person (face recognition) — S9.
class PersonModel extends Equatable {
  const PersonModel({
    required this.id,
    required this.name,
    this.imagePath,
    this.thumbnailPath,
    this.createdAt,
    this.uploadsRemaining,
  });

  final String id;
  final String name;
  final String? imagePath;
  final String? thumbnailPath;
  final DateTime? createdAt;
  final int? uploadsRemaining;

  factory PersonModel.fromJson(Map<String, dynamic> json) => PersonModel(
        id: (json['id'] ?? json['person_id'] ?? '').toString(),
        name: (json['name'] ?? '') as String,
        imagePath: json['image'] as String?,
        thumbnailPath: json['thumbnail'] as String?,
        createdAt: DateTime.tryParse((json['created_at'] ?? '') as String),
        uploadsRemaining: json['slots_remaining'] as int?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'image': imagePath,
        'thumbnail': thumbnailPath,
        'created_at': createdAt?.toIso8601String(),
        'slots_remaining': uploadsRemaining,
      };

  @override
  List<Object?> get props => [id, name, imagePath];
}

/// A recorded Live Assist session (live-assist/recordings/).
class RecordingModel extends Equatable {
  const RecordingModel({
    required this.id,
    required this.sessionId,
    required this.durationSeconds,
    this.downloadUrl,
    this.status = 'ready',
    this.createdAt,
    this.sizeBytes = 0,
    this.localPath,
  });

  final String id;
  final String sessionId;
  final int durationSeconds;
  final String? downloadUrl;
  final String status; // ready | downloading | downloaded | failed | expired
  final DateTime? createdAt;
  final int sizeBytes;
  final String? localPath;

  String get durationLabel {
    final m = (durationSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (durationSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  factory RecordingModel.fromJson(Map<String, dynamic> json) => RecordingModel(
        id: (json['recording_id'] ?? json['id'] ?? '').toString(),
        sessionId: (json['session_id'] ?? '') as String,
        durationSeconds: (json['duration'] ?? json['duration_seconds'] ?? 0) as int,
        downloadUrl: json['download_url'] as String?,
        status: (json['status'] ?? 'ready') as String,
        createdAt: DateTime.tryParse((json['created_at'] ?? '') as String),
        sizeBytes: (json['size'] ?? 0) as int,
      );

  Map<String, dynamic> toJson() => {
        'recording_id': id,
        'session_id': sessionId,
        'duration': durationSeconds,
        'download_url': downloadUrl,
        'status': status,
        'created_at': createdAt?.toIso8601String(),
        'size': sizeBytes,
      };

  RecordingModel copyWith({String? status, String? localPath}) => RecordingModel(
        id: id,
        sessionId: sessionId,
        durationSeconds: durationSeconds,
        downloadUrl: downloadUrl,
        status: status ?? this.status,
        createdAt: createdAt,
        sizeBytes: sizeBytes,
        localPath: localPath ?? this.localPath,
      );

  @override
  List<Object?> get props => [id, sessionId, status, durationSeconds];
}

/// Live Assist realtime session events surfaced to the UI.
enum LiveSessionEventType {
  connecting,
  connected,
  reconnecting,
  disconnected,
  uplinkDegraded,
  uplinkRecovered,
  limitReached,
  timeout,
  ended,
}

class LiveSessionEvent extends Equatable {
  const LiveSessionEvent(this.type, {this.message, this.data});

  final LiveSessionEventType type;
  final String? message;
  final Map<String, dynamic>? data;

  @override
  List<Object?> get props => [type, message];
}
