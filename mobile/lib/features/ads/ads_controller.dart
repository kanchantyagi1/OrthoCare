import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../models/ad.dart';
import '../auth/auth_controller.dart';

List<Ad> _parseAds(Map<String, dynamic> data) {
  final items = data['items'] as List<dynamic>? ?? (data['data'] as List<dynamic>? ?? []);
  return items.map((e) => Ad.fromJson(e as Map<String, dynamic>)).toList();
}

/// What the patient screens show. Public endpoint: patients have no account.
/// An ad failing to load must never get in the way of the app, so errors simply
/// mean "no ads".
final activeAdsProvider = FutureProvider.autoDispose<List<Ad>>((ref) async {
  try {
    return _parseAds(await ref.watch(apiClientProvider).get('/ads/active'));
  } catch (_) {
    return const [];
  }
});

/// Every ad, including paused and scheduled ones - admin only.
final adminAdsProvider = FutureProvider.autoDispose<List<Ad>>((ref) async {
  return _parseAds(await ref.watch(apiClientProvider).get('/ads'));
});

final adsActionsProvider = Provider((ref) => AdsActions(ref));

/// The fields the admin form edits. Dates are sent as ISO strings; an empty
/// string clears a field on the server.
class AdDraft {
  final String title;
  final String body;
  final String linkUrl;
  final bool isActive;
  final int sortOrder;
  final DateTime? startsAt;
  final DateTime? endsAt;

  const AdDraft({
    required this.title,
    this.body = '',
    this.linkUrl = '',
    this.isActive = true,
    this.sortOrder = 0,
    this.startsAt,
    this.endsAt,
  });

  Map<String, dynamic> toFields() => {
        'title': title.trim(),
        'body': body.trim(),
        'linkUrl': linkUrl.trim(),
        'isActive': isActive.toString(),
        'sortOrder': sortOrder.toString(),
        'startsAt': startsAt?.toUtc().toIso8601String() ?? '',
        'endsAt': endsAt?.toUtc().toIso8601String() ?? '',
      };
}

class AdsActions {
  final Ref _ref;
  AdsActions(this._ref);
  ApiClient get _api => _ref.read(apiClientProvider);

  void _refresh() {
    _ref.invalidate(adminAdsProvider);
    _ref.invalidate(activeAdsProvider);
  }

  Future<void> create(AdDraft draft, {String? imagePath, String? imageName}) async {
    await _api.sendForm('POST', '/ads',
        fields: draft.toFields(), filePath: imagePath, fileName: imageName, fileField: 'image');
    _refresh();
  }

  Future<void> update(
    String id,
    AdDraft draft, {
    String? imagePath,
    String? imageName,
    bool removeImage = false,
  }) async {
    await _api.sendForm('PUT', '/ads/$id',
        fields: {...draft.toFields(), if (removeImage) 'removeImage': 'true'},
        filePath: imagePath,
        fileName: imageName,
        fileField: 'image');
    _refresh();
  }

  /// Pause/resume without touching anything else.
  Future<void> setActive(String id, bool isActive) async {
    await _api.sendForm('PUT', '/ads/$id', fields: {'isActive': isActive.toString()});
    _refresh();
  }

  Future<void> delete(String id) async {
    await _api.delete('/ads/$id');
    _refresh();
  }
}
