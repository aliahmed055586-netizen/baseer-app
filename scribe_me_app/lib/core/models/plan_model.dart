import 'package:equatable/equatable.dart';

/// Subscription tiers recovered from the studied product surface.
enum PlanType {
  free,
  premiumMonthly,
  premiumYearly,
  maxMonthly,
  maxYearly;

  static PlanType parse(String? raw) => switch (raw) {
        'premium' || 'premium_monthly' => PlanType.premiumMonthly,
        'premium_yearly' => PlanType.premiumYearly,
        'max' || 'max_monthly' => PlanType.maxMonthly,
        'max_yearly' => PlanType.maxYearly,
        _ => PlanType.free,
      };

  String get id => switch (this) {
        PlanType.free => 'free',
        PlanType.premiumMonthly => 'premium',
        PlanType.premiumYearly => 'premium_yearly',
        PlanType.maxMonthly => 'max',
        PlanType.maxYearly => 'max_yearly',
      };

  bool get isSubscribed => this != PlanType.free;
  bool get isMax => this == PlanType.maxMonthly || this == PlanType.maxYearly;
}

class PlanModel extends Equatable {
  const PlanModel({
    required this.type,
    required this.name,
    required this.priceLabel,
    required this.period,
    required this.filesPerMonth,
    required this.photosPerBatch,
    required this.liveAssistMinutes,
    required this.maxFileSizeMb,
    this.highlight,
  });

  final PlanType type;
  final String name;
  final String priceLabel;
  final String period; // month | year
  final int filesPerMonth;
  final int photosPerBatch;
  final int liveAssistMinutes;
  final int maxFileSizeMb;
  final String? highlight;

  factory PlanModel.fromJson(Map<String, dynamic> json) => PlanModel(
        type: PlanType.parse(json['plan_type'] as String?),
        name: (json['plan_name'] ?? '') as String,
        priceLabel: (json['plan_price'] ?? '') as String,
        period: (json['period'] ?? 'month') as String,
        filesPerMonth: (json['files_per_month'] ?? 0) as int,
        photosPerBatch: (json['photos_per_batch'] ?? 0) as int,
        liveAssistMinutes: (json['live_assist_minutes'] ?? 0) as int,
        maxFileSizeMb: (json['max_file_size_mb'] ?? 15) as int,
        highlight: json['highlight'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'plan_type': type.id,
        'plan_name': name,
        'plan_price': priceLabel,
        'period': period,
        'files_per_month': filesPerMonth,
        'photos_per_batch': photosPerBatch,
        'live_assist_minutes': liveAssistMinutes,
        'max_file_size_mb': maxFileSizeMb,
        'highlight': highlight,
      };

  /// Static catalogue — mirrors the tier structure of the studied product
  /// (25/50/100 files, 3/6 photos, 5 h / 10 h live assist) using original copy.
  static const List<PlanModel> catalogue = [
    PlanModel(
      type: PlanType.free,
      name: 'Free',
      priceLabel: '0',
      period: 'month',
      filesPerMonth: 25,
      photosPerBatch: 3,
      liveAssistMinutes: 30,
      maxFileSizeMb: 15,
    ),
    PlanModel(
      type: PlanType.premiumMonthly,
      name: 'Premium',
      priceLabel: '4.99',
      period: 'month',
      filesPerMonth: 50,
      photosPerBatch: 6,
      liveAssistMinutes: 300,
      maxFileSizeMb: 15,
      highlight: 'save_up_to_20',
    ),
    PlanModel(
      type: PlanType.premiumYearly,
      name: 'Premium Yearly',
      priceLabel: '47.90',
      period: 'year',
      filesPerMonth: 50,
      photosPerBatch: 6,
      liveAssistMinutes: 300,
      maxFileSizeMb: 15,
      highlight: 'save_up_to_20',
    ),
    PlanModel(
      type: PlanType.maxMonthly,
      name: 'Max',
      priceLabel: '9.99',
      period: 'month',
      filesPerMonth: 100,
      photosPerBatch: 6,
      liveAssistMinutes: 600,
      maxFileSizeMb: 25,
    ),
    PlanModel(
      type: PlanType.maxYearly,
      name: 'Max Yearly',
      priceLabel: '95.90',
      period: 'year',
      filesPerMonth: 100,
      photosPerBatch: 6,
      liveAssistMinutes: 600,
      maxFileSizeMb: 25,
      highlight: 'save_up_to_20',
    ),
  ];

  static PlanModel byType(PlanType type) =>
      catalogue.firstWhere((p) => p.type == type, orElse: () => catalogue.first);

  @override
  List<Object?> get props => [type, name, priceLabel, period];
}
