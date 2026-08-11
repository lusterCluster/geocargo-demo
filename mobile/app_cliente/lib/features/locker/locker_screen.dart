import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api_client.dart';

/// Pantalla principal del cliente: su direccion de Miami siempre a un toque.
/// Es la razon numero uno por la que abre la app.
class LockerScreen extends StatefulWidget {
  const LockerScreen({super.key, required this.api});

  final ApiClient api;

  @override
  State<LockerScreen> createState() => _LockerScreenState();
}

class _LockerScreenState extends State<LockerScreen> {
  Map<String, dynamic>? _data;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await widget.api.get('/portal/me');
      if (mounted) setState(() => _data = data);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _copyAddress() async {
    final formatted = _data?['shippingAddress']?['formatted'] as String?;
    if (formatted == null) return;

    await Clipboard.setData(ClipboardData(text: formatted));
    await HapticFeedback.selectionClick();

    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(const SnackBar(
        content: Text('Dirección copiada. Pégala en la tienda al pagar.'),
        behavior: SnackBarBehavior.floating,
      ));
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_error!, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton(onPressed: _load, child: const Text('Reintentar')),
              ],
            ),
          ),
        ),
      );
    }

    if (_data == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final customer = _data!['customer'] as Map<String, dynamic>;
    final address = _data!['shippingAddress'] as Map<String, dynamic>;
    final account = _data!['account'] as Map<String, dynamic>?;

    return Scaffold(
      backgroundColor: const Color(0xFFF3F2EE),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const SizedBox(height: 12),
            Text('Casillero ${customer['lockerCode']}',
                style: const TextStyle(fontSize: 13, letterSpacing: 2.2, color: Color(0xFF7B8593))),
            const SizedBox(height: 4),
            Text('${customer['firstName']} ${customer['lastName'] ?? ''}',
                style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700, height: 1.05)),
            const SizedBox(height: 24),
            _AddressCard(address: address, onCopy: _copyAddress),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: _Figure(
                    value: '${account?['packagesInWarehouse'] ?? 0}',
                    label: 'En bodega',
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _Figure(
                    value: '\$${(account?['balanceDue'] ?? 0).toString()}',
                    label: 'Por pagar',
                    alert: (account?['balanceDue'] ?? 0) > 0,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AddressCard extends StatelessWidget {
  const _AddressCard({required this.address, required this.onCopy});

  final Map<String, dynamic> address;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFDAD8D1)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: const Color(0xFF0E1116),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: const Text('TU DIRECCIÓN EN MIAMI',
                style: TextStyle(color: Color(0xFFB9C2CD), fontSize: 11, letterSpacing: 2.2)),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  address['formatted'] as String,
                  style: const TextStyle(fontFamily: 'IBMPlexMono', fontSize: 15, height: 1.6),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: onCopy,
                    icon: const Icon(Icons.copy_all_outlined),
                    label: const Text('Copiar dirección'),
                    style: FilledButton.styleFrom(backgroundColor: const Color(0xFF12324F)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure({required this.value, required this.label, this.alert = false});

  final String value;
  final String label;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFDAD8D1)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label.toUpperCase(),
              style: const TextStyle(fontSize: 11, letterSpacing: 1.6, color: Color(0xFF7B8593))),
          const SizedBox(height: 6),
          Text(value,
              style: TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w700,
                color: alert ? const Color(0xFFC3352B) : const Color(0xFF0E1116),
              )),
        ],
      ),
    );
  }
}
