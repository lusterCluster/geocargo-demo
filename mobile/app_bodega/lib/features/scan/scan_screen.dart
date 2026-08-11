import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/scan_queue.dart';

/// Recepcion en bodega. Prioriza el ritmo del operador: escanear, pesar,
/// siguiente. Ningun dialogo interrumpe el flujo.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key, required this.queue, required this.warehouseId});

  final ScanQueue queue;
  final int warehouseId;

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: const [BarcodeFormat.code128, BarcodeFormat.code39, BarcodeFormat.qrCode, BarcodeFormat.ean13],
  );
  final _weightController = TextEditingController();

  String? _lastCode;
  DateTime _lastAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _pending = 0;
  int _sessionCount = 0;

  @override
  void initState() {
    super.initState();
    widget.queue.changes.listen((_) async {
      final pending = await widget.queue.pendingCount();
      if (mounted) setState(() => _pending = pending);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _weightController.dispose();
    super.dispose();
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    final code = capture.barcodes.firstOrNull?.rawValue?.trim().toUpperCase();
    if (code == null || code.length < 6) return;

    final now = DateTime.now();
    if (code == _lastCode && now.difference(_lastAt) < const Duration(seconds: 3)) return;

    _lastCode = code;
    _lastAt = now;

    await HapticFeedback.mediumImpact();
    await widget.queue.enqueue(
      trackingNumber: code,
      warehouseId: widget.warehouseId,
      weightLb: double.tryParse(_weightController.text.replaceAll(',', '.')),
    );

    if (!mounted) return;
    setState(() {
      _sessionCount++;
      _weightController.clear();
    });

    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(code, style: const TextStyle(fontFamily: 'IBMPlexMono', letterSpacing: 1.2)),
        duration: const Duration(milliseconds: 900),
        behavior: SnackBarBehavior.floating,
        backgroundColor: const Color(0xFF2F6F4E),
      ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0E1116),
      body: SafeArea(
        child: Column(
          children: [
            _Header(pending: _pending, session: _sessionCount),
            Expanded(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  MobileScanner(controller: _controller, onDetect: _onDetect),
                  IgnorePointer(
                    child: Container(
                      width: 280,
                      height: 140,
                      decoration: BoxDecoration(
                        border: Border.all(color: const Color(0xFFB8863B), width: 2),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Container(
              color: const Color(0xFF1C222B),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _weightController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      style: const TextStyle(color: Colors.white, fontSize: 22, fontFamily: 'IBMPlexMono'),
                      decoration: const InputDecoration(
                        labelText: 'Peso (lb)',
                        labelStyle: TextStyle(color: Color(0xFF8B95A3)),
                        enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFF3A424E))),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  SizedBox(
                    height: 56,
                    child: FilledButton.icon(
                      onPressed: _controller.toggleTorch,
                      icon: const Icon(Icons.flashlight_on_outlined),
                      label: const Text('Luz'),
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFF12324F)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.pending, required this.session});

  final int pending;
  final int session;

  @override
  Widget build(BuildContext context) {
    final offline = pending > 0;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      color: const Color(0xFF0E1116),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('BODEGA MIAMI',
                  style: TextStyle(color: Color(0xFF8B95A3), fontSize: 11, letterSpacing: 2.4)),
              Text('$session escaneados',
                  style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700)),
            ],
          ),
          Semantics(
            liveRegion: true,
            label: offline ? '$pending escaneos pendientes de enviar' : 'Todo sincronizado',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                border: Border.all(
                    color: offline ? const Color(0xFFB8863B) : const Color(0xFF2F6F4E), width: 1.5),
                borderRadius: BorderRadius.circular(2),
              ),
              child: Text(
                offline ? '$pending EN COLA' : 'SINCRONIZADO',
                style: TextStyle(
                  color: offline ? const Color(0xFFB8863B) : const Color(0xFF2F6F4E),
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.4,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
