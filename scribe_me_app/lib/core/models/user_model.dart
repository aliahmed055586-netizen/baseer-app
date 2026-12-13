import 'package:equatable/equatable.dart';

import 'plan_model.dart';

class UserModel extends Equatable {
  const UserModel({
    required this.id,
    required this.email,
    this.username = '',
    this.name = '',
    this.age,
    this.planType = PlanType.free,
    this.isSubscribed = false,
    this.planName = 'Free',
    this.planPrice = '0',
    this.planEndDate,
    this.remainingFiles = 25,
    this.remainingLiveMinutes = 30,
    this.aiName = 'Nova',
    this.aiPersonality = 'default',
    this.preferredName = '',
    this.voiceId,
    this.language = 'en',
    this.descriptionLanguage = 'en',
    this.responseSpeed = 'default',
    this.authProvider = 'email',
    this.knownPeopleCount = 0,
    this.knownPeopleLimit = 5,
    this.avatarUrl,
  });

  final String id;
  final String email;
  final String username;
  final String name;
  final int? age;
  final PlanType planType;
  final bool isSubscribed;
  final String planName;
  final String planPrice;
  final DateTime? planEndDate;
  final int remainingFiles;
  final int remainingLiveMinutes;
  final String aiName;
  final String aiPersonality;
  final String preferredName;
  final String? voiceId;
  final String language;
  final String descriptionLanguage;
  final String responseSpeed;
  final String authProvider;
  final int knownPeopleCount;
  final int knownPeopleLimit;
  final String? avatarUrl;

  PlanModel get plan => PlanModel.byType(planType);

  String get remainingLiveTimeFormatted {
    final h = remainingLiveMinutes ~/ 60;
    final m = remainingLiveMinutes % 60;
    return '${h}h ${m}m';
  }

  int get knownPeopleSlotsRemaining =>
      (knownPeopleLimit - knownPeopleCount).clamp(0, knownPeopleLimit);

  UserModel copyWith({
    String? id,
    String? email,
    String? username,
    String? name,
    int? age,
    PlanType? planType,
    bool? isSubscribed,
    String? planName,
    String? planPrice,
    DateTime? planEndDate,
    int? remainingFiles,
    int? remainingLiveMinutes,
    String? aiName,
    String? aiPersonality,
    String? preferredName,
    String? voiceId,
    String? language,
    String? descriptionLanguage,
    String? responseSpeed,
    String? authProvider,
    int? knownPeopleCount,
    int? knownPeopleLimit,
    String? avatarUrl,
  }) =>
      UserModel(
        id: id ?? this.id,
        email: email ?? this.email,
        username: username ?? this.username,
        name: name ?? this.name,
        age: age ?? this.age,
        planType: planType ?? this.planType,
        isSubscribed: isSubscribed ?? this.isSubscribed,
        planName: planName ?? this.planName,
        planPrice: planPrice ?? this.planPrice,
        planEndDate: planEndDate ?? this.planEndDate,
        remainingFiles: remainingFiles ?? this.remainingFiles,
        remainingLiveMinutes: remainingLiveMinutes ?? this.remainingLiveMinutes,
        aiName: aiName ?? this.aiName,
        aiPersonality: aiPersonality ?? this.aiPersonality,
        preferredName: preferredName ?? this.preferredName,
        voiceId: voiceId ?? this.voiceId,
        language: language ?? this.language,
        descriptionLanguage: descriptionLanguage ?? this.descriptionLanguage,
        responseSpeed: responseSpeed ?? this.responseSpeed,
        authProvider: authProvider ?? this.authProvider,
        knownPeopleCount: knownPeopleCount ?? this.knownPeopleCount,
        knownPeopleLimit: knownPeopleLimit ?? this.knownPeopleLimit,
        avatarUrl: avatarUrl ?? this.avatarUrl,
      );

  factory UserModel.fromJson(Map<String, dynamic> json) => UserModel(
        id: (json['user_id'] ?? json['id'] ?? '') .toString(),
        email: (json['email'] ?? '') as String,
        username: (json['username'] ?? '') as String,
        name: (json['name'] ?? '') as String,
        age: json['age'] as int?,
        planType: PlanType.parse(json['plan_type'] as String?),
        isSubscribed: (json['is_subscribed'] ?? false) as bool,
        planName: (json['plan_name'] ?? 'Free') as String,
        planPrice: (json['plan_price'] ?? '0') as String,
        planEndDate: json['end_date'] != null ? DateTime.tryParse(json['end_date'] as String) : null,
        remainingFiles: (json['remaining_files'] ?? 0) as int,
        remainingLiveMinutes: (json['remaining_live_minutes'] ?? 0) as int,
        aiName: (json['ai_name'] ?? 'Nova') as String,
        aiPersonality: (json['ai_personality'] ?? 'default') as String,
        preferredName: (json['preferred_name'] ?? '') as String,
        voiceId: json['voice_id'] as String?,
        language: (json['language'] ?? 'en') as String,
        descriptionLanguage: (json['description_language'] ?? 'en') as String,
        responseSpeed: (json['response_speed'] ?? 'default') as String,
        authProvider: (json['auth_provider'] ?? 'email') as String,
        knownPeopleCount: (json['known_people_count'] ?? 0) as int,
        knownPeopleLimit: (json['known_people_limit'] ?? 5) as int,
        avatarUrl: json['avatar_url'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'user_id': id,
        'email': email,
        'username': username,
        'name': name,
        'age': age,
        'plan_type': planType.id,
        'is_subscribed': isSubscribed,
        'plan_name': planName,
        'plan_price': planPrice,
        'end_date': planEndDate?.toIso8601String(),
        'remaining_files': remainingFiles,
        'remaining_live_minutes': remainingLiveMinutes,
        'ai_name': aiName,
        'ai_personality': aiPersonality,
        'preferred_name': preferredName,
        'voice_id': voiceId,
        'language': language,
        'description_language': descriptionLanguage,
        'response_speed': responseSpeed,
        'auth_provider': authProvider,
        'known_people_count': knownPeopleCount,
        'known_people_limit': knownPeopleLimit,
        'avatar_url': avatarUrl,
      };

  @override
  List<Object?> get props => [id, email, name, planType, remainingFiles, remainingLiveMinutes];
}

/// Envelope returned by the auth endpoints.
class AuthSession extends Equatable {
  const AuthSession({
    required this.accessToken,
    required this.refreshToken,
    required this.user,
  });

  final String accessToken;
  final String refreshToken;
  final UserModel user;

  factory AuthSession.fromJson(Map<String, dynamic> json) => AuthSession(
        accessToken: (json['access_token'] ?? '') as String,
        refreshToken: (json['refresh_token'] ?? '') as String,
        user: UserModel.fromJson((json['user'] as Map?)?.cast<String, dynamic>() ?? json),
      );

  @override
  List<Object?> get props => [accessToken, refreshToken, user];
}
