import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'autoscore_command.dart';

/// Metadata and installation state for an optional third-party model pack.
class ModelPackInfo {
  const ModelPackInfo({
    required this.id,
    required this.name,
    required this.algorithm,
    required this.licence,
    required this.licenceUrl,
    required this.upstream,
    required this.citation,
    required this.terms,
    required this.commercialUse,
    required this.experimental,
    required this.installed,
    required this.availableInThisBuild,
    this.availability = 'pending_permission',
    required this.sizeBytes,
  });

  final String id;
  final String name;
  final String algorithm;
  final String licence;
  final String licenceUrl;
  final String upstream;
  final String citation;
  final String terms;
  final bool commercialUse;
  final bool experimental;
  final bool installed;
  final bool availableInThisBuild;
  /// 'hosted', 'pending_release' or 'pending_permission'.
  final String availability;
  bool get isHosted => availability == 'hosted';
  final int sizeBytes;

  factory ModelPackInfo.fromJson(Map<String, dynamic> json) {
    return ModelPackInfo(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      algorithm: (json['algorithm'] as String?) ?? '',
      licence: (json['licence'] as String?) ?? '',
      licenceUrl: (json['licence_url'] as String?) ?? '',
      upstream: (json['upstream'] as String?) ?? '',
      citation: (json['citation'] as String?) ?? '',
      terms: (json['terms'] as String?) ?? '',
      commercialUse: (json['commercial_use'] as bool?) ?? false,
      experimental: (json['experimental'] as bool?) ?? false,
      installed: (json['installed'] as bool?) ?? false,
      availableInThisBuild: (json['available_in_this_build'] as bool?) ?? true,
      availability: (json['availability'] as String?) ?? 'pending_permission',
      sizeBytes: (json['size_bytes'] as num?)?.toInt() ?? 0,
    );
  }

  /// Human-readable download size using SI units to match CLI progress logs.
  String get formattedSize {
    if (sizeBytes < 1000) return '$sizeBytes B';
    if (sizeBytes < 1000000) {
      return '${(sizeBytes / 1000).toStringAsFixed(1)} KB';
    }
    if (sizeBytes < 1000000000) {
      return '${(sizeBytes / 1000000).toStringAsFixed(1)} MB';
    }
    return '${(sizeBytes / 1000000000).toStringAsFixed(2)} GB';
  }
}

/// Response payload emitted by `analyse-nidra --model-packs`.
class ModelPacksStatus {
  const ModelPacksStatus({
    required this.packsDir,
    required this.bundled,
    required this.packs,
  });

  final String packsDir;
  final List<String> bundled;
  final List<ModelPackInfo> packs;

  factory ModelPacksStatus.fromJson(Map<String, dynamic> json) {
    final rawBundled = (json['bundled'] as List<dynamic>?) ?? const [];
    final rawPacks = (json['packs'] as List<dynamic>?) ?? const [];
    return ModelPacksStatus(
      packsDir: (json['packs_dir'] as String?) ?? '',
      bundled: rawBundled.map((e) => e.toString()).toList(),
      packs: rawPacks
          .whereType<Map<String, dynamic>>()
          .map(ModelPackInfo.fromJson)
          .toList(),
    );
  }
}

/// Queries `analyse-nidra --model-packs` for installed and available packs.
Future<ModelPacksStatus> fetchModelPacksStatus() async {
  final exe = detectAnalyseNidraExecutable();
  final result = await Process.run(exe, const ['--model-packs']);
  if (result.exitCode != 0) {
    final err = result.stderr.toString().trim();
    throw ProcessException(
      exe,
      const ['--model-packs'],
      err.isNotEmpty ? err : 'Exited with code ${result.exitCode}',
      result.exitCode,
    );
  }
  final decoded = jsonDecode(result.stdout.toString());
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Unexpected JSON payload from --model-packs.');
  }
  return ModelPacksStatus.fromJson(decoded);
}

/// Installs [packId] via `analyse-nidra --install-model-pack <id> --accept-license`.
Future<void> installModelPack(
  String packId, {
  void Function(String line)? onProgress,
}) async {
  final exe = detectAnalyseNidraExecutable();
  final args = ['--install-model-pack', packId, '--accept-license'];
  final process = await Process.start(exe, args);

  final stderrLines = <String>[];
  void handleLine(String line, {required bool collectError}) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return;
    if (collectError) stderrLines.add(trimmed);
    onProgress?.call(trimmed);
  }

  final outDone = process.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen((line) => handleLine(line, collectError: false))
      .asFuture<void>();
  final errDone = process.stderr
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen((line) => handleLine(line, collectError: true))
      .asFuture<void>();

  final exitCode = await process.exitCode;
  await Future.wait([outDone, errDone]);
  if (exitCode != 0) {
    final detail = stderrLines.isNotEmpty
        ? stderrLines.join('\n')
        : 'Exited with code $exitCode';
    throw ProcessException(exe, args, detail, exitCode);
  }
}

/// Opens the modal dialog for viewing and installing optional model packs.
Future<void> showModelPacksDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const ModelPacksDialog(),
  );
}

/// Dialog listing bundled and optional downloadable staging model packs.
class ModelPacksDialog extends StatefulWidget {
  const ModelPacksDialog({
    super.key,
    this.loadStatus,
    this.onInstallPack,
  });

  final Future<ModelPacksStatus> Function()? loadStatus;
  final Future<void> Function(
    String packId, {
    void Function(String line)? onProgress,
  })? onInstallPack;

  @override
  State<ModelPacksDialog> createState() => _ModelPacksDialogState();
}

class _ModelPacksDialogState extends State<ModelPacksDialog> {
  ModelPacksStatus? _status;
  bool _loading = true;
  String? _error;
  String? _installingId;
  String? _progressLine;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final loader = widget.loadStatus ?? fetchModelPacksStatus;
      final status = await loader();
      if (!mounted) return;
      setState(() {
        _status = status;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Failed to load model packs: $e';
        _loading = false;
      });
    }
  }

  Future<void> _handleInstall(ModelPackInfo pack) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (_) => _LicenceAcceptanceDialog(pack: pack),
    );
    if (accepted != true || !mounted) return;

    setState(() {
      _installingId = pack.id;
      _progressLine = 'Starting download…';
      _error = null;
    });

    try {
      final installer = widget.onInstallPack ?? installModelPack;
      await installer(
        pack.id,
        onProgress: (line) {
          if (!mounted) return;
          setState(() => _progressLine = line);
        },
      );
      if (!mounted) return;
      setState(() {
        _installingId = null;
        _progressLine = null;
      });
      await _reload();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _installingId = null;
        _progressLine = null;
        _error = 'Failed to install ${pack.name}: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final busy = _loading || _installingId != null;

    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.download_for_offline_outlined),
          SizedBox(width: 8),
          Text('Optional Staging Add-ons'),
        ],
      ),
      content: SizedBox(
        width: 720,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 540),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (status != null) _buildHeaderBanner(context, status),
              if (_error != null) ...[
                const SizedBox(height: 8),
                _buildErrorBanner(context, _error!),
              ],
              const SizedBox(height: 10),
              Expanded(child: _buildBody(context, status)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: busy ? null : _reload,
          icon: const Icon(Icons.refresh, size: 18),
          label: const Text('Refresh'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  Widget _buildHeaderBanner(BuildContext context, ModelPacksStatus status) {
    final bundledNames = status.bundled.isEmpty
        ? 'None'
        : status.bundled.map((b) => b.toUpperCase()).join(', ');
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Bundled: $bundledNames (always available)',
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Install directory: ',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
              ),
              Expanded(
                child: SelectableText(
                  status.packsDir,
                  style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(BuildContext context, String message) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.red.shade50,
        border: Border.all(color: Colors.red.shade200),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, color: Colors.red.shade700, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: SelectableText(
              message,
              style: TextStyle(color: Colors.red.shade900, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context, ModelPacksStatus? status) {
    if (_loading && status == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: CircularProgressIndicator(),
        ),
      );
    }
    if (status == null) {
      return Center(
        child: Text(
          _error ?? 'Unable to inspect model packs.',
          textAlign: TextAlign.center,
        ),
      );
    }
    if (status.packs.isEmpty) {
      return const Center(child: Text('No optional add-ons listed.'));
    }

    return ListView.separated(
      itemCount: status.packs.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) => _buildPackCard(context, status.packs[index]),
    );
  }

  Widget _buildPackCard(BuildContext context, ModelPackInfo pack) {
    final isInstallingThis = _installingId == pack.id;
    final anotherInstalling = _installingId != null && !isInstallingThis;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            pack.name,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                          Text(
                            '(${pack.formattedSize})',
                            style: TextStyle(
                              color: Colors.grey.shade700,
                              fontSize: 12,
                            ),
                          ),
                          if (pack.installed)
                            _badge('Installed', Colors.green.shade100, Colors.green.shade900),
                          if (!pack.commercialUse)
                            _badge('Non-commercial', Colors.amber.shade100, Colors.amber.shade900)
                          else
                            _badge('Commercial OK', Colors.blue.shade50, Colors.blue.shade900),
                          if (pack.experimental)
                            _badge('Experimental', Colors.orange.shade100, Colors.orange.shade900),
                          if (!pack.availableInThisBuild)
                            _badge('Requires GPL build', Colors.grey.shade200, Colors.grey.shade800),
                          if (!pack.isHosted)
                            _badge(
                              pack.availability == 'pending_release'
                                  ? 'Coming soon'
                                  : 'Awaiting author permission',
                              Colors.red.shade50,
                              Colors.red.shade900,
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Licence: ${pack.licence}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        pack.terms,
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade800,
                        ),
                      ),
                      if (pack.citation.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Citation: ${pack.citation}',
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.grey.shade700,
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                      ],
                      const SizedBox(height: 6),
                      _urlLine('Upstream', pack.upstream),
                      _urlLine('Licence URL', pack.licenceUrl),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                _buildActionButton(
                  pack: pack,
                  isInstallingThis: isInstallingThis,
                  anotherInstalling: anotherInstalling,
                ),
              ],
            ),
            if (isInstallingThis) ...[
              const SizedBox(height: 10),
              const LinearProgressIndicator(),
              if (_progressLine != null) ...[
                const SizedBox(height: 4),
                Text(
                  _progressLine!,
                  style: TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                    color: Colors.grey.shade700,
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildActionButton({
    required ModelPackInfo pack,
    required bool isInstallingThis,
    required bool anotherInstalling,
  }) {
    if (pack.installed) {
      return OutlinedButton.icon(
        onPressed: null,
        icon: const Icon(Icons.check_circle_outline, size: 16),
        label: const Text('Installed'),
      );
    }
    if (!pack.availableInThisBuild) {
      return const OutlinedButton(
        onPressed: null,
        child: Text('Unavailable in MIT build'),
      );
    }
    if (!pack.isHosted) {
      return const OutlinedButton(
        onPressed: null,
        child: Text('Not yet available'),
      );
    }
    return FilledButton.icon(
      onPressed: (isInstallingThis || anotherInstalling)
          ? null
          : () => _handleInstall(pack),
      icon: const Icon(Icons.download, size: 16),
      label: Text(isInstallingThis ? 'Installing…' : 'Install…'),
    );
  }

  Widget _badge(String text, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }

  Widget _urlLine(String label, String url) {
    if (url.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$label: ',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: Colors.grey.shade700,
            ),
          ),
          Expanded(
            child: SelectableText(
              url,
              style: TextStyle(
                fontSize: 11,
                color: Colors.blue.shade800,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LicenceAcceptanceDialog extends StatefulWidget {
  const _LicenceAcceptanceDialog({required this.pack});

  final ModelPackInfo pack;

  @override
  State<_LicenceAcceptanceDialog> createState() =>
      _LicenceAcceptanceDialogState();
}

class _LicenceAcceptanceDialogState extends State<_LicenceAcceptanceDialog> {
  bool _accepted = false;

  @override
  Widget build(BuildContext context) {
    final pack = widget.pack;
    return AlertDialog(
      title: Text('Accept Licence — ${pack.name}'),
      content: SizedBox(
        width: 540,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Licence: ${pack.licence}',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 8),
              Text(pack.terms, style: const TextStyle(fontSize: 13)),
              if (pack.citation.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'Citation: ${pack.citation}',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.grey.shade700,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Text(
                'Download size: ${pack.formattedSize}',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
              ),
              const SizedBox(height: 6),
              if (pack.upstream.isNotEmpty) ...[
                const Text(
                  'Upstream repository:',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                SelectableText(
                  pack.upstream,
                  style: TextStyle(fontSize: 12, color: Colors.blue.shade800),
                ),
                const SizedBox(height: 6),
              ],
              if (pack.licenceUrl.isNotEmpty) ...[
                const Text(
                  'Licence URL:',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                SelectableText(
                  pack.licenceUrl,
                  style: TextStyle(fontSize: 12, color: Colors.blue.shade800),
                ),
                const SizedBox(height: 10),
              ],
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _accepted,
                onChanged: (v) => setState(() => _accepted = v ?? false),
                title: Text(
                  'I have read and accept the licence terms for ${pack.name}',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _accepted ? () => Navigator.of(context).pop(true) : null,
          child: const Text('Accept & Download'),
        ),
      ],
    );
  }
}
