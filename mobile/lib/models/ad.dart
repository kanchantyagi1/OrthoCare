import '../core/config/app_config.dart';

/// An admin-managed banner ad (e.g. a medicine or brace offer) shown at the top
/// of the patient screens.
class Ad {
  final String id;
  final String title;
  final String? body;
  final String? linkUrl;

  /// Path relative to the API (`/ads/<id>/image?v=...`), or null when there is no image.
  final String? imagePath;
  final bool isActive;
  final int sortOrder;
  final DateTime? startsAt;
  final DateTime? endsAt;

  const Ad({
    required this.id,
    required this.title,
    this.body,
    this.linkUrl,
    this.imagePath,
    this.isActive = true,
    this.sortOrder = 0,
    this.startsAt,
    this.endsAt,
  });

  String? get imageUrl => imagePath == null ? null : '${AppConfig.apiBaseUrl}$imagePath';

  /// Active, but outside its start/end window - so patients don't see it right now.
  bool isScheduledOut(DateTime now) =>
      (startsAt != null && startsAt!.isAfter(now)) || (endsAt != null && !endsAt!.isAfter(now));

  factory Ad.fromJson(Map<String, dynamic> json) => Ad(
        id: json['id'] as String,
        title: json['title'] as String? ?? '',
        body: json['body'] as String?,
        linkUrl: json['linkUrl'] as String?,
        imagePath: json['imageUrl'] as String?,
        isActive: json['isActive'] as bool? ?? true,
        sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
        startsAt: DateTime.tryParse(json['startsAt'] as String? ?? '')?.toLocal(),
        endsAt: DateTime.tryParse(json['endsAt'] as String? ?? '')?.toLocal(),
      );
}
