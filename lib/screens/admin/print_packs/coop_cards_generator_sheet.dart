// lib/screens/admin/print_packs/coop_cards_generator_sheet.dart

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:ringmaster_show/theme/app_theme.dart';

import '../coop_numbers_screen.dart';
import '../closeout/data/loaders/coop_cards_report_loader.dart';
import '../closeout/models/coop_cards/coop_cards_report_data.dart';
import '../closeout/pdf/builders/coop_cards_report_pdf.dart';
import 'print_pack_pdf_helpers.dart';
import 'print_pack_wave.dart';

// =======================================================

class CoopCardsGeneratorSheet extends StatefulWidget {
  final String showId;
  final String showName;
  final PrintPackWave? printWave;

  const CoopCardsGeneratorSheet({
    super.key,
    required this.showId,
    required this.showName,
    this.printWave,
  });

  @override
  State<CoopCardsGeneratorSheet> createState() =>
      _CoopCardsGeneratorSheetState();
}

class _CoopCardsGeneratorSheetState extends State<CoopCardsGeneratorSheet> {
  bool _building = false;
  String? _msg;
  String _buildStatus = '';
  String _scope = 'all';
  CoopCardOrder _cardOrder = CoopCardOrder.coopNumber;

  String _safeFileName(String value) {
    final cleaned = value
        .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
    return cleaned.isEmpty ? 'show' : cleaned;
  }

  String? get _loaderScope => _scope == 'all' ? null : _scope;

  String get _pdfName {
    final order = _cardOrder == CoopCardOrder.coopNumber
        ? ''
        : '_by_${_cardOrder.name}';
    return '${_safeFileName(widget.showName)}_coop_cards_$_scope$order${widget.printWave?.fileSuffix ?? ''}.pdf';
  }

  String get _scopeLabel {
    switch (_scope) {
      case 'open':
        return 'Open';
      case 'youth':
        return 'Youth';
      default:
        return 'All';
    }
  }

  Future<void> _openCoopNumbers() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AdminCoopNumbersScreen(
          showId: widget.showId,
          showName: widget.showName,
        ),
      ),
    );
  }

  Future<Uint8List> _buildPdfBytes() async {
    if (mounted) {
      setState(() {
        _buildStatus = 'Loading coop card data...';
      });
    }

    await Future<void>.delayed(const Duration(milliseconds: 50));

    final loader = CoopCardsReportLoader();
    final data = await loader
        .load(
          showId: widget.showId,
          scope: _loaderScope,
          order: _cardOrder,
          printWave: widget.printWave,
        )
        .timeout(
          const Duration(seconds: 90),
          onTimeout: () => throw TimeoutException(
            'Loading coop card data took longer than 90 seconds.',
          ),
        );

    if (data.cards.isEmpty) {
      throw StateError(
        _scope == 'all'
            ? 'No assigned coop numbers with active entries were found.'
            : 'No $_scopeLabel coop cards with active entries were found.',
      );
    }

    if (mounted) {
      setState(() {
        _buildStatus =
            'Building ${data.cardCount} coop cards (${(data.cardCount / 4).ceil()} pages)...';
      });
    }

    await Future<void>.delayed(const Duration(milliseconds: 50));

    final builder = await CoopCardsReportPdfBuilder.fromAssets();
    return builder
        .build(data)
        .timeout(
          const Duration(seconds: 120),
          onTimeout: () => throw TimeoutException(
            'Building the coop card PDF took longer than 2 minutes.',
          ),
        );
  }

  Future<void> _previewPdf() async {
    if (_building) return;

    setState(() {
      _building = true;
      _msg = null;
      _buildStatus = 'Starting...';
    });

    try {
      final bytes = await _buildPdfBytes();
      if (!mounted) return;
      setState(() => _buildStatus = 'Opening print preview...');

      await Printing.layoutPdf(name: _pdfName, onLayout: (_) async => bytes);

      if (!mounted) return;
      setState(() {
        _building = false;
        _buildStatus = '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _building = false;
        _buildStatus = '';
        _msg = 'Failed to generate coop cards: $e';
      });
    }
  }

  Future<void> _savePdf() async {
    if (_building) return;

    setState(() {
      _building = true;
      _msg = null;
      _buildStatus = 'Starting...';
    });

    try {
      final bytes = await _buildPdfBytes();
      if (mounted) {
        setState(() => _buildStatus = 'Waiting for save location...');
      }
      final path = await savePdfToUserChosenLocation(
        bytes: bytes,
        suggestedName: _pdfName,
      );

      if (!mounted) return;
      setState(() {
        _building = false;
        _buildStatus = '';
        _msg = path == null ? 'Save cancelled.' : 'Coop cards saved to $path';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _building = false;
        _buildStatus = '';
        _msg = 'Failed to generate coop cards: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final failed = _msg?.startsWith('Failed') ?? false;

    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 8,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Generate Coop Cards',
              style: Theme.of(
                context,
              ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            Text(
              widget.printWave?.labelFor(widget.showName) ?? widget.showName,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment<String>(value: 'all', label: Text('All')),
                ButtonSegment<String>(value: 'open', label: Text('Open')),
                ButtonSegment<String>(value: 'youth', label: Text('Youth')),
              ],
              selected: {_scope},
              onSelectionChanged: _building
                  ? null
                  : (values) => setState(() => _scope = values.first),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
              ),
              child: AppTheme.surfaceTextScope(
                context,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DropdownButtonFormField<CoopCardOrder>(
                      initialValue: _cardOrder,
                      isExpanded: true,
                      dropdownColor: AppColors.surface,
                      iconEnabledColor: AppColors.text,
                      decoration: const InputDecoration(
                        labelText: 'Arrange cards by',
                        labelStyle: TextStyle(color: AppColors.muted),
                        floatingLabelStyle: TextStyle(
                          color: AppColors.secondaryButton,
                        ),
                      ),
                      items: [
                        for (final order in CoopCardOrder.values)
                          DropdownMenuItem(
                            value: order,
                            child: Text(
                              order.label,
                              style: const TextStyle(color: AppColors.text),
                            ),
                          ),
                      ],
                      onChanged: _building
                          ? null
                          : (order) {
                              if (order != null) {
                                setState(() => _cardOrder = order);
                              }
                            },
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Cards print four per US Letter page. Each card is 4 in. × 4.5 in. and includes a full cut border.',
                    ),
                  ],
                ),
              ),
            ),
            if (_msg != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: failed ? AppColors.dangerBg : AppColors.successBg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _msg!,
                  style: TextStyle(
                    color: failed ? AppColors.danger : AppColors.success,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: _building ? null : _previewPdf,
              icon: _building
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.print_outlined),
              label: Text(
                _building
                    ? (_buildStatus.isEmpty ? 'Building...' : _buildStatus)
                    : 'Preview / Print',
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _building ? null : _savePdf,
              icon: const Icon(Icons.download_outlined),
              label: const Text('Save PDF'),
            ),
            const SizedBox(height: 10),
            TextButton.icon(
              onPressed: _building ? null : _openCoopNumbers,
              icon: const Icon(Icons.sell_outlined),
              label: const Text('Manage Coop Numbers'),
            ),
          ],
        ),
      ),
    );
  }
}
