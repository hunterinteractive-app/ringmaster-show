import 'package:ringmaster_show/services/page_refresh_navigation.dart';
import 'package:flutter/material.dart';
import 'package:ringmaster_show/theme/app_theme.dart';

import '../services/square_checkout_service.dart';
import '../widgets/ringmaster_page_shell.dart';
import 'cart_screen.dart';
import 'my_entries_screen.dart';

class SquarePaymentReturnScreen extends StatefulWidget {
  const SquarePaymentReturnScreen({super.key, required this.uri});

  final Uri uri;

  @override
  State<SquarePaymentReturnScreen> createState() =>
      _SquarePaymentReturnScreenState();
}

class _SquarePaymentReturnScreenState extends State<SquarePaymentReturnScreen> {
  static const _maxStatusChecks = 16;
  static const _statusCheckInterval = Duration(seconds: 2);

  bool _loading = true;
  bool _navigating = false;
  String? _error;
  SquarePaymentAttemptStatus? _status;

  String get _cartId => (widget.uri.queryParameters['cart_id'] ?? '').trim();
  String get _paymentSessionId =>
      (widget.uri.queryParameters['payment_session_id'] ?? '').trim();

  @override
  void initState() {
    super.initState();
    _poll();
  }

  Future<void> _poll() async {
    if (_cartId.isEmpty || _paymentSessionId.isEmpty) {
      setState(() {
        _loading = false;
        _error =
            'This Square return link is missing its RingMaster payment reference.';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    SquarePaymentAttemptStatus? latest;
    for (var attempt = 0; attempt < _maxStatusChecks; attempt++) {
      try {
        final status = await SquareCheckoutService.loadAttemptStatus(
          cartId: _cartId,
          paymentSessionId: _paymentSessionId,
          reconcileIfPending: attempt % 3 == 0,
        );
        latest = status;
        if (!status.pending) break;
      } catch (_) {
        // A temporary status lookup error does not settle the payment.
      }
      if (!mounted) return;
      if (attempt + 1 < _maxStatusChecks) {
        await Future<void>.delayed(_statusCheckInterval);
        if (!mounted) return;
      }
    }
    if (!mounted) return;
    setState(() {
      _status = latest;
      _loading = false;
      if (latest == null) {
        _error =
            'We couldn’t check your payment. Refresh its status before paying again.';
      } else if (!latest.finalized && !latest.terminal && !latest.pending) {
        _error =
            'This payment needs review. Contact support before paying again.';
      }
    });
    if (latest?.finalized == true) {
      await Future<void>.delayed(const Duration(milliseconds: 900));
      if (!mounted) return;
      setState(() => _navigating = true);
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          settings: const RefreshLocation(RefreshPage.entries).settings(),
          builder: (_) => const MyEntriesScreen(),
        ),
      );
    }
  }

  void _returnToCart() {
    final status = _status;
    if (status == null || !status.terminal || status.finalized) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => CartScreen(
          cartId: _cartId,
          showId: status.showId,
          showName: status.showName,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final finalized = status?.finalized == true;
    final terminal = status?.terminal == true;
    return RingMasterPageShell(
      title: 'Square Payment',
      subtitle: finalized
          ? 'Payment confirmed'
          : 'Confirming your Square payment…',
      showBackButton: false,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: AppTheme.surfaceTextScope(
            context,
            child: Card(
              margin: const EdgeInsets.all(24),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_loading || _navigating) ...[
                      const CircularProgressIndicator(),
                      const SizedBox(height: 18),
                      Text(
                        _navigating
                            ? 'Payment confirmed. Opening your submitted entries…'
                            : 'Confirming your Square payment. Wait for confirmation before paying again.',
                        textAlign: TextAlign.center,
                      ),
                    ] else if (finalized) ...[
                      const Icon(
                        Icons.check_circle,
                        color: Colors.green,
                        size: 52,
                      ),
                      const SizedBox(height: 12),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          'Payment confirmed. Your entries were submitted successfully.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ] else if (terminal) ...[
                      Semantics(
                        liveRegion: true,
                        child: Icon(
                          Icons.error_outline,
                          color: AppColors.danger,
                          size: 52,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          status?.failureMessage ??
                              'This Square payment was not completed. Your cart remains available.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: _returnToCart,
                        child: const Text('Return to Cart'),
                      ),
                    ] else if (_error != null) ...[
                      Semantics(
                        liveRegion: true,
                        child: Icon(
                          Icons.error_outline,
                          color: AppColors.danger,
                          size: 52,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Semantics(
                        liveRegion: true,
                        child: Text(_error!, textAlign: TextAlign.center),
                      ),
                      const SizedBox(height: 16),
                      OutlinedButton(
                        onPressed: _poll,
                        child: const Text('Refresh Status'),
                      ),
                    ] else ...[
                      const Icon(
                        Icons.schedule,
                        color: Colors.orange,
                        size: 52,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Square is still confirming this payment. Refresh its status before paying again.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: _poll,
                        child: const Text('Refresh Status'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
