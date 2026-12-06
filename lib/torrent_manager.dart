// مدير التورنت: يتواصل مع الجسر الأصلي (Kotlin / libtorrent) عبر MethodChannel
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const MethodChannel _torrentChannel = MethodChannel('com.dropdownload/torrent');

String torrentFmtBytes(num bytes) {
  if (bytes <= 0) return '0 B';
  const List<String> units = <String>['B', 'KB', 'MB', 'GB', 'TB'];
  double v = bytes.toDouble();
  int i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(i == 0 ? 0 : (v >= 100 ? 0 : 1))} ${units[i]}';
}

String torrentFmtSpeed(num bytesPerSec) => '${torrentFmtBytes(bytesPerSec)}/ث';

String torrentFmtEta(int seconds) {
  if (seconds <= 0) return '--';
  if (seconds < 60) return '$seconds ث';
  if (seconds < 3600) return '${seconds ~/ 60} د';
  if (seconds < 86400) return '${seconds ~/ 3600} س ${(seconds % 3600) ~/ 60} د';
  return '${seconds ~/ 86400} يوم';
}

const List<String> kTorrentVideoExts = <String>['mp4', 'mkv', 'avi', 'mov', 'wmv', 'flv', 'webm', 'm4v', 'ts', 'mpg', 'mpeg', '3gp'];

bool torrentIsVideo(String path) {
  final int dot = path.lastIndexOf('.');
  if (dot < 0) return false;
  return kTorrentVideoExts.contains(path.substring(dot + 1).toLowerCase());
}

class TorrentFileEntry {
  final int index;
  final String path;
  final int size;
  bool selected;

  TorrentFileEntry({required this.index, required this.path, required this.size, this.selected = true});

  String get name => path.split('/').last;
  bool get isVideo => torrentIsVideo(path);

  factory TorrentFileEntry.fromMap(Map<dynamic, dynamic> m) {
    return TorrentFileEntry(
      index: (m['index'] as num?)?.toInt() ?? 0,
      path: (m['path'] ?? '').toString(),
      size: (m['size'] as num?)?.toInt() ?? 0,
      selected: m['selected'] == null ? true : (m['selected'] == true),
    );
  }
}

class TorrentMeta {
  final String token;
  final String name;
  final String hash;
  final int totalSize;
  final bool isPrivate;
  final List<TorrentFileEntry> files;

  TorrentMeta({
    required this.token,
    required this.name,
    required this.hash,
    required this.totalSize,
    required this.isPrivate,
    required this.files,
  });

  factory TorrentMeta.fromMap(Map<dynamic, dynamic> m) {
    final List<TorrentFileEntry> files = <TorrentFileEntry>[];
    final dynamic raw = m['files'];
    if (raw is List) {
      for (final dynamic f in raw) {
        if (f is Map) files.add(TorrentFileEntry.fromMap(f));
      }
    }
    return TorrentMeta(
      token: (m['token'] ?? '').toString(),
      name: (m['name'] ?? '').toString(),
      hash: (m['hash'] ?? '').toString(),
      totalSize: (m['totalSize'] as num?)?.toInt() ?? 0,
      isPrivate: m['isPrivate'] == true,
      files: files,
    );
  }
}

class TorrentItem {
  final String hash;
  final String name;
  final String savePath;
  final String state;
  final double progress;
  final int downloadRate;
  final int uploadRate;
  final int peers;
  final int seeds;
  final int totalWanted;
  final int totalDone;
  final int totalSize;
  final bool paused;
  final bool completed;
  final int fileCount;
  final int selectedCount;

  const TorrentItem({
    required this.hash,
    required this.name,
    required this.savePath,
    required this.state,
    required this.progress,
    required this.downloadRate,
    required this.uploadRate,
    required this.peers,
    required this.seeds,
    required this.totalWanted,
    required this.totalDone,
    required this.totalSize,
    required this.paused,
    required this.completed,
    required this.fileCount,
    required this.selectedCount,
  });

  factory TorrentItem.fromMap(Map<dynamic, dynamic> m) {
    return TorrentItem(
      hash: (m['hash'] ?? '').toString(),
      name: (m['name'] ?? '').toString(),
      savePath: (m['savePath'] ?? '').toString(),
      state: (m['state'] ?? 'ADDING').toString(),
      progress: (m['progress'] as num?)?.toDouble() ?? 0.0,
      downloadRate: (m['downloadRate'] as num?)?.toInt() ?? 0,
      uploadRate: (m['uploadRate'] as num?)?.toInt() ?? 0,
      peers: (m['peers'] as num?)?.toInt() ?? 0,
      seeds: (m['seeds'] as num?)?.toInt() ?? 0,
      totalWanted: (m['totalWanted'] as num?)?.toInt() ?? 0,
      totalDone: (m['totalDone'] as num?)?.toInt() ?? 0,
      totalSize: (m['totalSize'] as num?)?.toInt() ?? 0,
      paused: m['paused'] == true,
      completed: m['completed'] == true,
      fileCount: (m['fileCount'] as num?)?.toInt() ?? 0,
      selectedCount: (m['selectedCount'] as num?)?.toInt() ?? 0,
    );
  }

  bool get isActive => !completed && !paused;

  int get etaSeconds {
    if (downloadRate <= 0) return 0;
    final int remaining = totalWanted - totalDone;
    if (remaining <= 0) return 0;
    return remaining ~/ downloadRate;
  }

  String get statusLabel {
    if (completed || state == 'COMPLETED') return 'مكتمل';
    if (paused || state == 'PAUSED') return 'متوقف';
    if (state.contains('METADATA')) return 'جلب البيانات';
    if (state.contains('CHECK')) return 'فحص الملفات';
    if (state == 'DOWNLOADING') return peers == 0 ? 'البحث عن مصادر' : 'جارٍ التحميل';
    if (state == 'ADDING') return 'جارٍ الإضافة';
    return state;
  }
}

class TorrentManager extends ChangeNotifier {
  TorrentManager._();
  static final TorrentManager instance = TorrentManager._();

  List<TorrentItem> items = <TorrentItem>[];
  void Function()? onActivityChanged;

  Timer? _timer;
  bool _initialized = false;
  bool _polling = false;
  bool _lastActive = false;

  bool get hasActive => items.any((TorrentItem t) => t.isActive);
  int get totalDownRate => items.fold<int>(0, (int a, TorrentItem t) => a + t.downloadRate);
  int get totalUpRate => items.fold<int>(0, (int a, TorrentItem t) => a + t.uploadRate);

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    try {
      await _torrentChannel.invokeMethod('init');
    } catch (_) {}
    await refresh();
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) => refresh());
  }

  Future<void> refresh() async {
    if (_polling) return;
    _polling = true;
    try {
      final dynamic raw = await _torrentChannel.invokeMethod('list');
      final List<TorrentItem> next = <TorrentItem>[];
      if (raw is List) {
        for (final dynamic m in raw) {
          if (m is Map) next.add(TorrentItem.fromMap(m));
        }
      }
      items = next;
      notifyListeners();
      final bool active = hasActive;
      if (active != _lastActive) {
        _lastActive = active;
        final void Function()? cb = onActivityChanged;
        if (cb != null) cb();
      }
    } catch (_) {
    } finally {
      _polling = false;
    }
  }

  Future<String?> pickTorrentFile() async {
    final dynamic r = await _torrentChannel.invokeMethod('pickTorrent');
    return r == null ? null : r.toString();
  }

  Future<TorrentMeta> inspect(String source) async {
    final dynamic r = await _torrentChannel.invokeMethod('inspect', <String, dynamic>{'source': source});
    return TorrentMeta.fromMap(r as Map<dynamic, dynamic>);
  }

  Future<void> start(TorrentMeta meta, List<int> selected, String savePath) async {
    await _torrentChannel.invokeMethod('start', <String, dynamic>{
      'token': meta.token,
      'selected': selected,
      'savePath': savePath,
    });
    await refresh();
  }

  Future<List<TorrentFileEntry>> details(String hash) async {
    final dynamic r = await _torrentChannel.invokeMethod('details', <String, dynamic>{'hash': hash});
    final List<TorrentFileEntry> out = <TorrentFileEntry>[];
    if (r is List) {
      for (final dynamic m in r) {
        if (m is Map) out.add(TorrentFileEntry.fromMap(m));
      }
    }
    return out;
  }

  Future<void> pause(String hash) async {
    await _torrentChannel.invokeMethod('pause', <String, dynamic>{'hash': hash});
    await refresh();
  }

  Future<void> resume(String hash) async {
    await _torrentChannel.invokeMethod('resume', <String, dynamic>{'hash': hash});
    await refresh();
  }

  Future<void> remove(String hash, {bool deleteFiles = false}) async {
    await _torrentChannel.invokeMethod('remove', <String, dynamic>{'hash': hash, 'deleteFiles': deleteFiles});
    await refresh();
  }

  /// تنزيل ملف .torrent من رابط ويب إلى مجلد مؤقت، ويعيد مساره (أو null عند الفشل)
  Future<String?> downloadTorrentFile(String url, {String referer = '', String userAgent = ''}) async {
    final HttpClient client = HttpClient();
    client.badCertificateCallback = (X509Certificate cert, String host, int port) => true;
    try {
      final HttpClientRequest req = await client.getUrl(Uri.parse(url));
      req.followRedirects = true;
      if (userAgent.isNotEmpty) req.headers.set('User-Agent', userAgent);
      if (referer.isNotEmpty) req.headers.set('Referer', referer);
      final HttpClientResponse res = await req.close();
      if (res.statusCode >= 400) return null;
      final Directory dir = await Directory.systemTemp.createTemp('torrent_');
      final File file = File('${dir.path}/dl_${DateTime.now().millisecondsSinceEpoch}.torrent');
      final IOSink sink = file.openWrite();
      await res.pipe(sink);
      return file.path;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
