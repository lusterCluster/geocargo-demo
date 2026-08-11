import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'api_client.dart';

enum QueueState { pending, sending, failed }

class QueuedScan {
  QueuedScan({
    required this.id,
    required this.trackingNumber,
    required this.warehouseId,
    required this.capturedAt,
    required this.idempotencyKey,
    this.weightLb,
    this.lengthIn,
    this.widthIn,
    this.heightIn,
    this.photoPaths = const [],
    this.attempts = 0,
    this.nextAttemptAt,
    this.state = QueueState.pending,
    this.lastError,
  });

  final String id;
  final String trackingNumber;
  final int warehouseId;
  final DateTime capturedAt;
  final String idempotencyKey;
  final double? weightLb;
  final double? lengthIn;
  final double? widthIn;
  final double? heightIn;
  final List<String> photoPaths;
  final int attempts;
  final DateTime? nextAttemptAt;
  final QueueState state;
  final String? lastError;

  Map<String, Object?> toRow() => {
        'id': id,
        'tracking_number': trackingNumber,
        'warehouse_id': warehouseId,
        'captured_at': capturedAt.toIso8601String(),
        'idempotency_key': idempotencyKey,
        'weight_lb': weightLb,
        'length_in': lengthIn,
        'width_in': widthIn,
        'height_in': heightIn,
        'photo_paths': jsonEncode(photoPaths),
        'attempts': attempts,
        'next_attempt_at': nextAttemptAt?.toIso8601String(),
        'state': state.name,
        'last_error': lastError,
      };

  static QueuedScan fromRow(Map<String, Object?> row) => QueuedScan(
        id: row['id']! as String,
        trackingNumber: row['tracking_number']! as String,
        warehouseId: row['warehouse_id']! as int,
        capturedAt: DateTime.parse(row['captured_at']! as String),
        idempotencyKey: row['idempotency_key']! as String,
        weightLb: row['weight_lb'] as double?,
        lengthIn: row['length_in'] as double?,
        widthIn: row['width_in'] as double?,
        heightIn: row['height_in'] as double?,
        photoPaths: (jsonDecode(row['photo_paths'] as String? ?? '[]') as List).cast<String>(),
        attempts: row['attempts']! as int,
        nextAttemptAt: row['next_attempt_at'] == null ? null : DateTime.parse(row['next_attempt_at']! as String),
        state: QueueState.values.byName(row['state']! as String),
        lastError: row['last_error'] as String?,
      );
}

/// Cola local que garantiza que ningun escaneo se pierda cuando cae la senal.
/// La clave de idempotencia se genera en el dispositivo: reintentar nunca crea
/// dos recibos para el mismo paquete.
class ScanQueue {
  ScanQueue(this._db, this._api);

  final Database _db;
  final ApiClient _api;
  final _uuid = const Uuid();
  final _changes = StreamController<List<QueuedScan>>.broadcast();

  Timer? _timer;
  bool _draining = false;

  Stream<List<QueuedScan>> get changes => _changes.stream;

  static Future<Database> open() {
    return openDatabase(
      'gerocargo_scans.db',
      version: 1,
      onCreate: (db, _) => db.execute('''
        CREATE TABLE scans (
          id TEXT PRIMARY KEY,
          tracking_number TEXT NOT NULL,
          warehouse_id INTEGER NOT NULL,
          captured_at TEXT NOT NULL,
          idempotency_key TEXT NOT NULL UNIQUE,
          weight_lb REAL,
          length_in REAL,
          width_in REAL,
          height_in REAL,
          photo_paths TEXT NOT NULL DEFAULT '[]',
          attempts INTEGER NOT NULL DEFAULT 0,
          next_attempt_at TEXT,
          state TEXT NOT NULL DEFAULT 'pending',
          last_error TEXT
        )
      '''),
    );
  }

  void start() {
    _timer ??= Timer.periodic(const Duration(seconds: 8), (_) => drain());
    Connectivity().onConnectivityChanged.listen((result) {
      if (!result.contains(ConnectivityResult.none)) drain();
    });
  }

  void dispose() {
    _timer?.cancel();
    _changes.close();
  }

  Future<QueuedScan> enqueue({
    required String trackingNumber,
    required int warehouseId,
    double? weightLb,
    double? lengthIn,
    double? widthIn,
    double? heightIn,
    List<String> photoPaths = const [],
  }) async {
    final scan = QueuedScan(
      id: _uuid.v4(),
      trackingNumber: trackingNumber.trim().toUpperCase(),
      warehouseId: warehouseId,
      capturedAt: DateTime.now().toUtc(),
      idempotencyKey: _uuid.v4(),
      weightLb: weightLb,
      lengthIn: lengthIn,
      widthIn: widthIn,
      heightIn: heightIn,
      photoPaths: photoPaths,
    );

    await _db.insert('scans', scan.toRow());
    await _emit();
    unawaited(drain());
    return scan;
  }

  Future<void> drain() async {
    if (_draining) return;
    _draining = true;

    try {
      final now = DateTime.now().toUtc();
      final rows = await _db.query(
        'scans',
        where: 'state IN (?, ?) AND (next_attempt_at IS NULL OR next_attempt_at <= ?)',
        whereArgs: [QueueState.pending.name, QueueState.failed.name, now.toIso8601String()],
        orderBy: 'captured_at ASC',
        limit: 25,
      );

      for (final row in rows) {
        final scan = QueuedScan.fromRow(row);
        if (scan.attempts >= 10) continue;

        await _db.update('scans', {'state': QueueState.sending.name}, where: 'id = ?', whereArgs: [scan.id]);

        try {
          await _api.post(
            '/warehouse/intake',
            idempotencyKey: scan.idempotencyKey,
            body: {
              'trackingNumber': scan.trackingNumber,
              'warehouseId': scan.warehouseId,
              'weightLb': scan.weightLb,
              'lengthIn': scan.lengthIn,
              'widthIn': scan.widthIn,
              'heightIn': scan.heightIn,
              'offlineQueuedAt': scan.capturedAt.toIso8601String(),
              'deviceId': await _api.deviceId(),
            },
          );

          for (final path in scan.photoPaths) {
            await _api.upload('/warehouse/intake/${scan.idempotencyKey}/photo', path);
          }

          await _db.delete('scans', where: 'id = ?', whereArgs: [scan.id]);
        } on ApiException catch (e) {
          await _reschedule(scan, e.message, permanent: e.statusCode >= 400 && e.statusCode < 500 && e.statusCode != 429);
        } catch (e) {
          await _reschedule(scan, e.toString(), permanent: false);
        }
      }
    } finally {
      _draining = false;
      await _emit();
    }
  }

  Future<int> pendingCount() async {
    final result = await _db.rawQuery('SELECT COUNT(*) AS c FROM scans');
    return Sqflite.firstIntValue(result) ?? 0;
  }

  Future<List<QueuedScan>> failed() async {
    final rows = await _db.query('scans', where: 'state = ?', whereArgs: [QueueState.failed.name]);
    return rows.map(QueuedScan.fromRow).toList();
  }

  Future<void> _reschedule(QueuedScan scan, String error, {required bool permanent}) async {
    final attempts = scan.attempts + 1;
    final delay = Duration(seconds: 1 << attempts.clamp(0, 7));

    await _db.update(
      'scans',
      {
        'state': permanent ? QueueState.failed.name : QueueState.pending.name,
        'attempts': attempts,
        'next_attempt_at': DateTime.now().toUtc().add(delay).toIso8601String(),
        'last_error': error,
      },
      where: 'id = ?',
      whereArgs: [scan.id],
    );
  }

  Future<void> _emit() async {
    final rows = await _db.query('scans', orderBy: 'captured_at DESC', limit: 50);
    _changes.add(rows.map(QueuedScan.fromRow).toList());
  }
}
