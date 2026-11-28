import 'dart:async';
import 'dart:math' as math;

import 'package:drift/drift.dart';

import '../db/database.dart';
import 'protocol.dart';
import 'sync_tables.dart';

/// 一条已建立的同步连接（由传输层提供，如蓝牙 RFCOMM）。
abstract class SyncChannel {
  Future<void> send(Uint8List frame);
  Stream<Uint8List> get incoming;
  Future<void> close();
}

/// 一次同步会话的结果统计。
class SyncResult {
  final String peerDeviceId;
  final String peerName;
  final int applied; // 从对端应用的行数
  final int sent; // 发给对端的行数
  final int failed; // 收到但单行落库失败的行数
  final Duration duration;

  const SyncResult({
    required this.peerDeviceId,
    required this.peerName,
    required this.applied,
    required this.sent,
    this.failed = 0,
    required this.duration,
  });

  @override
  String toString() {
    final failedText = failed > 0 ? '，$failed 条未能写入' : '';
    return '与 $peerName 同步完成：收到 $applied 条，发出 $sent 条$failedText'
        '（${duration.inSeconds}s）';
  }
}

/// 每帧最多多少行。小批量可避免蓝牙缓冲区被一个大帧长期占满。
const int _batchSize = 50;

/// 会话空闲超时：每收到一帧 / 每发完一批都会重新计时，
/// 不再用一个固定的总时长卡死大数据量同步。
const Duration sessionIdleTimeout = Duration(seconds: 60);

/// 同步会话引擎：握手 → 双向增量 → LWW 落库 → 更新对端游标。
///
/// 协议时序（双向独立）：
///   连接后双方立即发 hello(id, name)
///   收到 hello → 查本端 sync_peers 得该对端游标 → 发送其后的变更（分批）→ 发 end
///   收到 data → 逐行 LWW 落库
///   双方 end 俱到 → 对端 lastSyncAt 更新为已发送行的最新时间戳
///
/// 关键点：
/// - 所有表的增量都必须用**同一个**起始游标查询；发送过程中不能推进
///   查询游标，否则后面的表（例如自定义标签）会被跳过。
/// - 接收到的分片串行处理，确保 end 不会早于前面 data 的落库完成。
class SyncEngine {
  final AppDatabase db;
  final String myDeviceId;
  final String myDeviceName;
  final void Function(String status)? onStatus;

  SyncEngine({
    required this.db,
    required this.myDeviceId,
    required this.myDeviceName,
    this.onStatus,
  });

  /// 在 [channel] 上执行一次完整会话。
  Future<SyncResult> run(SyncChannel channel) async {
    final startedAt = DateTime.now().millisecondsSinceEpoch;
    final adapters = buildSyncAdapters(db);
    final codec = FrameCodec();
    final decoder = codec.decoder();

    var peerDeviceId = '';
    var peerName = '';
    var sentAll = false;
    var receivedAll = false;
    var aborted = false;
    var applied = 0;
    var failed = 0;
    var sent = 0;
    var newCursor = 0;

    final completer = Completer<SyncResult>();
    Timer? watchdog;

    /// 任意方向的进展都会重置空闲超时。
    void touch() {
      watchdog?.cancel();
      watchdog = Timer(sessionIdleTimeout, () {
        if (!completer.isCompleted) {
          completer.completeError(
            TimeoutException('同步会话超时（${sessionIdleTimeout.inSeconds}s 无进展）'),
          );
        }
      });
    }

    void fail(Object error, [StackTrace? stackTrace]) {
      aborted = true;
      if (!completer.isCompleted) {
        completer.completeError(error, stackTrace);
      }
    }

    void maybeFinish() {
      if (sentAll && receivedAll && !completer.isCompleted) {
        completer.complete(
          SyncResult(
            peerDeviceId: peerDeviceId,
            peerName: peerName.isEmpty ? peerDeviceId : peerName,
            applied: applied,
            sent: sent,
            failed: failed,
            duration: Duration(
              milliseconds: DateTime.now().millisecondsSinceEpoch - startedAt,
            ),
          ),
        );
      }
    }

    Future<void> sendAllChanges() async {
      try {
        final known = await (db.select(
          db.syncPeers,
        )..where((t) => t.peerDeviceId.equals(peerDeviceId))).getSingleOrNull();
        // 本次会话所有表都从同一个游标开始查；不要边发边改它。
        final since = known?.lastSyncAt ?? 0;
        newCursor = since;
        onStatus?.call('正在比对增量…');

        for (final adapter in adapters) {
          if (aborted) return;
          final changes = await adapter.changesSince(since);
          for (var i = 0; i < changes.length; i += _batchSize) {
            if (aborted) return;
            final batch = changes.sublist(
              i,
              math.min(i + _batchSize, changes.length),
            );
            sent += batch.length;
            for (final row in batch) {
              newCursor = math.max(newCursor, row['updatedAt'] as int? ?? 0);
            }
            await channel.send(
              codec.encode(
                SyncMessage.data(
                  deviceId: myDeviceId,
                  table: adapter.name,
                  rows: batch,
                ),
              ),
            );
            touch();
            onStatus?.call('已发送 $sent 条，正在继续…');
          }
        }
        await channel.send(codec.encode(SyncMessage.end(myDeviceId)));
        touch();
        sentAll = true;
        maybeFinish();
      } catch (e, st) {
        fail(e, st);
      }
    }

    Future<void> handleMessage(SyncMessage msg) async {
      switch (msg.type) {
        case 'hello':
          peerDeviceId = msg.deviceId;
          peerName = msg.deviceName;
          onStatus?.call('已连接 $peerName');
          unawaited(sendAllChanges());
        case 'data':
          SyncTableAdapter? adapter;
          for (final a in adapters) {
            if (a.name == msg.table) {
              adapter = a;
              break;
            }
          }
          // 未知表可能来自更新版本的对端：忽略，保持向前兼容。
          if (adapter == null) return;
          for (final row in msg.rows) {
            try {
              if (await adapter.applyLww(row)) applied++;
            } catch (_) {
              // 单行数据有问题不应让整场同步失败，否则一个坏行就会
              // 卡死后续所有数据；失败条数会出现在同步结果里。
              failed++;
            }
          }
          onStatus?.call('正在同步…已接收 $applied 条');
        case 'end':
          receivedAll = true;
          maybeFinish();
      }
    }

    // 用 Future 链串行化分片处理：Dart Stream 不会等待 async 回调，
    // 若并发处理，end 可能先于前面 data 的落库完成，导致丢数据。
    var chain = Future<void>.value();
    final sub = channel.incoming.listen(
      (chunk) {
        touch();
        chain = chain
            .then((_) async {
              if (aborted) return;
              for (final msg in decoder.push(chunk)) {
                if (aborted) return;
                await handleMessage(msg);
              }
            })
            .catchError((Object e, StackTrace st) {
              fail(e, st);
            });
      },
      onError: (Object e, StackTrace st) => fail(e, st),
      onDone: () {
        chain = chain
            .then((_) {
              if (!receivedAll && !completer.isCompleted) {
                fail(ProtocolException('连接已断开（未收到结束标记）'));
              }
            })
            .catchError((Object e, StackTrace st) {
              fail(e, st);
            });
      },
      cancelOnError: true,
    );

    touch();
    unawaited(
      channel
          .send(
            codec.encode(
              SyncMessage.hello(
                deviceId: myDeviceId,
                deviceName: myDeviceName,
                cursors: const {},
              ),
            ),
          )
          .catchError((Object e, StackTrace st) => fail(e, st)),
    );

    try {
      final result = await completer.future;
      // 游标 = 本轮成功发送行的全局时间戳高水位（跨表取最大）。
      await db
          .into(db.syncPeers)
          .insertOnConflictUpdate(
            SyncPeersCompanion(
              peerDeviceId: Value(peerDeviceId),
              peerName: Value(result.peerName),
              lastSyncAt: Value(newCursor),
            ),
          );
      return result;
    } finally {
      watchdog?.cancel();
      await sub.cancel();
    }
  }
}

class TimeoutException implements Exception {
  final String message;
  TimeoutException(this.message);
  @override
  String toString() => 'TimeoutException: $message';
}
