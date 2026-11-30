import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/app_theme.dart';
import '../../../models/ad.dart';
import '../../../widgets/loading_overlay.dart';
import '../../ads/ads_controller.dart';

/// Admin: the banner ads patients see at the top of the app (e.g. medicines).
class AdsManagementScreen extends ConsumerWidget {
  const AdsManagementScreen({super.key});

  Future<void> _openEditor(BuildContext context, {Ad? ad}) {
    return Navigator.of(context).push(
      MaterialPageRoute(fullscreenDialog: true, builder: (_) => AdEditorScreen(ad: ad)),
    );
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref, Ad ad) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this ad?'),
        content: Text('"${ad.title}" will be removed from the patient app.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.urgent),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(adsActionsProvider).delete(ad.id);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not delete: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ads = ref.watch(adminAdsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Ads')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openEditor(context),
        icon: const Icon(Icons.add),
        label: const Text('New ad'),
      ),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(adminAdsProvider),
        child: ads.when(
          loading: () => const LoadingOverlay(),
          error: (e, _) => ErrorRetryView(message: e.toString(), onRetry: () => ref.invalidate(adminAdsProvider)),
          data: (items) {
            if (items.isEmpty) {
              return const EmptyStateView(
                icon: Icons.campaign_outlined,
                message: 'No ads yet. Ads you add appear at the top of the patient app.',
              );
            }
            return ListView.separated(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 96 + MediaQuery.paddingOf(context).bottom),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, i) => _AdTile(
                ad: items[i],
                onEdit: () => _openEditor(context, ad: items[i]),
                onDelete: () => _confirmDelete(context, ref, items[i]),
                onToggle: (v) async {
                  try {
                    await ref.read(adsActionsProvider).setActive(items[i].id, v);
                  } catch (e) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not update: $e')));
                    }
                  }
                },
              ),
            );
          },
        ),
      ),
    );
  }
}

class _AdTile extends StatelessWidget {
  const _AdTile({required this.ad, required this.onEdit, required this.onDelete, required this.onToggle});

  final Ad ad;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final status = !ad.isActive
        ? ('Paused', scheme.onSurfaceVariant)
        : ad.isScheduledOut(DateTime.now())
            ? ('Scheduled / ended', AppTheme.warning)
            : ('Live', AppTheme.success);

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onEdit,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                child: SizedBox(
                  width: 72,
                  height: 72,
                  child: ad.imageUrl != null
                      ? Image.network(ad.imageUrl!, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const _NoImage())
                      : const _NoImage(),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(ad.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                    if ((ad.body ?? '').isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        ad.body!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Text(
                      status.$1,
                      style: theme.textTheme.labelMedium?.copyWith(color: status.$2, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
              Column(
                children: [
                  Switch(value: ad.isActive, onChanged: onToggle),
                  IconButton(
                    tooltip: 'Delete',
                    onPressed: onDelete,
                    icon: const Icon(Icons.delete_outline),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NoImage extends StatelessWidget {
  const _NoImage();

  @override
  Widget build(BuildContext context) => const ColoredBox(
        color: AppTheme.navy,
        child: Center(child: Icon(Icons.medication_outlined, color: Colors.white)),
      );
}

/// Create or edit one ad.
class AdEditorScreen extends ConsumerStatefulWidget {
  const AdEditorScreen({super.key, this.ad});

  final Ad? ad;

  @override
  ConsumerState<AdEditorScreen> createState() => _AdEditorScreenState();
}

class _AdEditorScreenState extends ConsumerState<AdEditorScreen> {
  final _formKey = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.ad?.title ?? '');
  late final _body = TextEditingController(text: widget.ad?.body ?? '');
  late final _link = TextEditingController(text: widget.ad?.linkUrl ?? '');
  late final _order = TextEditingController(text: '${widget.ad?.sortOrder ?? 0}');
  late bool _active = widget.ad?.isActive ?? true;
  late DateTime? _startsAt = widget.ad?.startsAt;
  late DateTime? _endsAt = widget.ad?.endsAt;

  PlatformFile? _image;
  bool _removeImage = false;
  bool _saving = false;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _link.dispose();
    _order.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    final file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['jpg', 'jpeg', 'png', 'webp']);
    if (file?.path == null) return;
    if (await File(file!.path!).length() > 2 * 1024 * 1024) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Image must be 2 MB or smaller.')));
      }
      return;
    }
    setState(() {
      _image = file;
      _removeImage = false;
    });
  }

  Future<void> _pickDate({required bool start}) async {
    final now = DateTime.now();
    final current = start ? _startsAt : _endsAt;
    final picked = await showDatePicker(
      context: context,
      initialDate: current ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 5),
    );
    if (picked == null) return;
    setState(() {
      // Starts at the beginning of the day; ends at the end of it.
      if (start) {
        _startsAt = DateTime(picked.year, picked.month, picked.day);
      } else {
        _endsAt = DateTime(picked.year, picked.month, picked.day, 23, 59, 59);
      }
    });
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_startsAt != null && _endsAt != null && !_endsAt!.isAfter(_startsAt!)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('The end date must be after the start date.')));
      return;
    }
    final draft = AdDraft(
      title: _title.text,
      body: _body.text,
      linkUrl: _link.text,
      isActive: _active,
      sortOrder: int.tryParse(_order.text.trim()) ?? 0,
      startsAt: _startsAt,
      endsAt: _endsAt,
    );
    setState(() => _saving = true);
    try {
      final actions = ref.read(adsActionsProvider);
      if (widget.ad == null) {
        await actions.create(draft, imagePath: _image?.path, imageName: _image?.name);
      } else {
        await actions.update(widget.ad!.id, draft,
            imagePath: _image?.path, imageName: _image?.name, removeImage: _removeImage);
      }
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not save: $e')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dateFmt = DateFormat.yMMMd();
    final existingImage = !_removeImage && _image == null ? widget.ad?.imageUrl : null;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.ad == null ? 'New ad' : 'Edit ad'),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Save'),
          ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + MediaQuery.paddingOf(context).bottom),
          children: [
            TextFormField(
              controller: _title,
              maxLength: 120,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Title *', hintText: 'e.g. Calcium + Vitamin D3 – 20% off'),
              validator: (v) => (v ?? '').trim().isEmpty ? 'A title is required' : null,
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _body,
              maxLength: 500,
              minLines: 2,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Description'),
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _link,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Link (optional)',
                hintText: 'https://…',
                helperText: 'Opens when a patient taps the ad',
              ),
              validator: (v) {
                final text = (v ?? '').trim();
                if (text.isEmpty) return null;
                final uri = Uri.tryParse(text);
                final ok = uri != null && (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty;
                return ok ? null : 'Enter a full link starting with https://';
              },
            ),
            const SizedBox(height: 20),
            Text('Image', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            _ImagePreview(file: _image, networkUrl: existingImage),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _pickImage,
                  icon: const Icon(Icons.image_outlined),
                  label: Text(_image != null || existingImage != null ? 'Change image' : 'Choose image'),
                ),
                if (_image != null || existingImage != null)
                  TextButton.icon(
                    onPressed: () => setState(() {
                      _image = null;
                      _removeImage = widget.ad?.imagePath != null;
                    }),
                    icon: const Icon(Icons.close),
                    label: const Text('Remove image'),
                  ),
              ],
            ),
            Text(
              'JPEG, PNG or WebP, up to 2 MB. A wide image (about 3:1) fits the banner best.',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 20),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Show to patients'),
              subtitle: const Text('Turn off to pause without deleting'),
              value: _active,
              onChanged: (v) => setState(() => _active = v),
            ),
            const SizedBox(height: 8),
            Text('Schedule (optional)', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                InputChip(
                  avatar: const Icon(Icons.event_outlined, size: 18),
                  label: Text(_startsAt == null ? 'Start: now' : 'Start: ${dateFmt.format(_startsAt!)}'),
                  onPressed: () => _pickDate(start: true),
                  onDeleted: _startsAt == null ? null : () => setState(() => _startsAt = null),
                ),
                InputChip(
                  avatar: const Icon(Icons.event_busy_outlined, size: 18),
                  label: Text(_endsAt == null ? 'End: never' : 'End: ${dateFmt.format(_endsAt!)}'),
                  onPressed: () => _pickDate(start: false),
                  onDeleted: _endsAt == null ? null : () => setState(() => _endsAt = null),
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _order,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Display order',
                helperText: 'Lower numbers show first',
              ),
              validator: (v) => int.tryParse((v ?? '').trim()) == null ? 'Enter a whole number' : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _ImagePreview extends StatelessWidget {
  const _ImagePreview({this.file, this.networkUrl});

  final PlatformFile? file;
  final String? networkUrl;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget child;
    if (file?.path != null) {
      child = Image.file(File(file!.path!), fit: BoxFit.cover);
    } else if (networkUrl != null) {
      child = Image.network(networkUrl!, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const _NoImage());
    } else {
      child = Center(
        child: Text('No image - the ad shows as a plain card', style: TextStyle(color: scheme.onSurfaceVariant)),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
      child: Container(
        height: 120,
        width: double.infinity,
        color: scheme.surfaceContainer,
        child: child,
      ),
    );
  }
}
