// مشغل الفيديو الاحترافي (بنمط Netflix / Disney+)
// المحرك: video_player — الواجهة: مبنية بالكامل داخل هذا الملف
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:open_filex/open_filex.dart';
import 'package:video_player/video_player.dart';

const MethodChannel _playerNative = MethodChannel('com.dropdownload/native');

class ProPlayerItem {
  final String title;
  final String path;
  final String? subtitlePath;
  final int startPositionMs;

  const ProPlayerItem({
    required this.title,
    required this.path,
    this.subtitlePath,
    this.startPositionMs = 0,
  });
}

class _Cue {
  final Duration start;
  final Duration end;
  final String text;
  const _Cue(this.start, this.end, this.text);
}

class _SubSource {
  final String label;
  final String path;
  const _SubSource(this.label, this.path);
}

// ---------------------------------------------------------------------
// قراءة ملفات الترجمة (SRT / VTT) مع دعم ترميز windows-1256 العربي
// ---------------------------------------------------------------------
const Map<int, int> _cp1256 = {
  0x80: 0x20AC, 0x81: 0x067E, 0x82: 0x201A, 0x83: 0x0192, 0x84: 0x201E, 0x85: 0x2026, 0x86: 0x2020, 0x87: 0x2021,
  0x88: 0x02C6, 0x89: 0x2030, 0x8A: 0x0679, 0x8B: 0x2039, 0x8C: 0x0152, 0x8D: 0x0686, 0x8E: 0x0698, 0x8F: 0x0688,
  0x90: 0x06AF, 0x91: 0x2018, 0x92: 0x2019, 0x93: 0x201C, 0x94: 0x201D, 0x95: 0x2022, 0x96: 0x2013, 0x97: 0x2014,
  0x98: 0x06A9, 0x99: 0x2122, 0x9A: 0x0691, 0x9B: 0x203A, 0x9C: 0x0153, 0x9D: 0x200C, 0x9E: 0x200D, 0x9F: 0x06BA,
  0xA1: 0x060C, 0xAA: 0x06BE, 0xBA: 0x061B, 0xBF: 0x061F,
  0xC0: 0x06C1, 0xC1: 0x0621, 0xC2: 0x0622, 0xC3: 0x0623, 0xC4: 0x0624, 0xC5: 0x0625, 0xC6: 0x0626, 0xC7: 0x0627,
  0xC8: 0x0628, 0xC9: 0x0629, 0xCA: 0x062A, 0xCB: 0x062B, 0xCC: 0x062C, 0xCD: 0x062D, 0xCE: 0x062E, 0xCF: 0x062F,
  0xD0: 0x0630, 0xD1: 0x0631, 0xD2: 0x0632, 0xD3: 0x0633, 0xD4: 0x0634, 0xD5: 0x0635, 0xD6: 0x0636,
  0xD8: 0x0637, 0xD9: 0x0638, 0xDA: 0x0639, 0xDB: 0x063A, 0xDC: 0x0640, 0xDD: 0x0641, 0xDE: 0x0642, 0xDF: 0x0643,
  0xE1: 0x0644, 0xE3: 0x0645, 0xE4: 0x0646, 0xE5: 0x0647, 0xE6: 0x0648, 0xEC: 0x0649, 0xED: 0x064A,
  0xF0: 0x064B, 0xF1: 0x064C, 0xF2: 0x064D, 0xF3: 0x064E, 0xF5: 0x064F, 0xF6: 0x0650, 0xF8: 0x0651, 0xFA: 0x0652,
  0xFD: 0x200E, 0xFE: 0x200F, 0xFF: 0x06D2,
};

String _decodeSubtitleBytes(List<int> input) {
  List<int> bytes = input;
  if (bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) {
    bytes = bytes.sublist(3);
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    // ليس UTF-8: نجرب windows-1256
  }
  final StringBuffer sb = StringBuffer();
  for (final int b in bytes) {
    if (b < 0x80) {
      sb.writeCharCode(b);
    } else {
      sb.writeCharCode(_cp1256[b] ?? b);
    }
  }
  return sb.toString();
}

Duration _cueTime(String? h, String m, String s, String ms) {
  final int msv = int.parse(ms.padRight(3, '0'));
  return Duration(
    hours: h == null ? 0 : int.parse(h),
    minutes: int.parse(m),
    seconds: int.parse(s),
    milliseconds: msv,
  );
}

List<_Cue> _parseSubtitles(String raw) {
  final String text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final List<String> blocks = text.split(RegExp(r'\n\s*\n'));
  final RegExp timeRe = RegExp(
    r'(?:(\d{1,2}):)?(\d{1,2}):(\d{2})[,.](\d{1,3})\s*-->\s*(?:(\d{1,2}):)?(\d{1,2}):(\d{2})[,.](\d{1,3})',
  );
  final RegExp tagRe = RegExp(r'<[^>]*>');
  final RegExp assRe = RegExp(r'\{[^}]*\}');
  final List<_Cue> out = <_Cue>[];
  for (final String block in blocks) {
    final List<String> lines = block.split('\n');
    int timeLine = -1;
    for (int i = 0; i < lines.length; i++) {
      if (lines[i].contains('-->')) {
        timeLine = i;
        break;
      }
    }
    if (timeLine < 0) continue;
    final RegExpMatch? m = timeRe.firstMatch(lines[timeLine]);
    if (m == null) continue;
    try {
      final Duration start = _cueTime(m.group(1), m.group(2)!, m.group(3)!, m.group(4)!);
      final Duration end = _cueTime(m.group(5), m.group(6)!, m.group(7)!, m.group(8)!);
      final String body = lines.sublist(timeLine + 1).join('\n').replaceAll(tagRe, '').replaceAll(assRe, '').trim();
      if (body.isEmpty) continue;
      out.add(_Cue(start, end, body));
    } catch (_) {}
  }
  out.sort((a, b) => a.start.compareTo(b.start));
  return out;
}

String _langLabel(String code) {
  final String c = code.toLowerCase();
  if (c == 'ar' || c == 'ara' || c == 'arabic') return 'العربية';
  if (c == 'en' || c == 'eng' || c == 'english') return 'English';
  if (c == 'fr' || c == 'fre' || c == 'fra') return 'Français';
  if (c == 'es' || c == 'spa') return 'Español';
  if (c == 'tr' || c == 'tur') return 'Türkçe';
  return code;
}

Future<List<_SubSource>> _findSubtitleSources(ProPlayerItem item) async {
  final List<_SubSource> out = <_SubSource>[];
  try {
    final File video = File(item.path);
    final Directory dir = video.parent;
    final String name = item.path.split('/').last;
    final int dot = name.lastIndexOf('.');
    final String base = (dot > 0 ? name.substring(0, dot) : name).toLowerCase();
    final List<FileSystemEntity> entities = await dir.list().toList();
    for (final FileSystemEntity e in entities) {
      if (e is! File) continue;
      final String fn = e.path.split('/').last;
      final String lower = fn.toLowerCase();
      if (!(lower.endsWith('.srt') || lower.endsWith('.vtt'))) continue;
      if (!lower.startsWith(base)) continue;
      String rest = fn.substring(base.length, fn.length - 4);
      while (rest.isNotEmpty && (rest.startsWith('.') || rest.startsWith('_') || rest.startsWith('-') || rest.startsWith(' '))) {
        rest = rest.substring(1);
      }
      out.add(_SubSource(rest.isEmpty ? 'ترجمة' : _langLabel(rest), e.path));
    }
  } catch (_) {}
  final String? hint = item.subtitlePath;
  if (hint != null && hint.isNotEmpty && !out.any((s) => s.path == hint)) {
    try {
      if (await File(hint).exists()) out.add(_SubSource('ترجمة', hint));
    } catch (_) {}
  }
  out.sort((a, b) {
    final int pa = a.label == 'العربية' ? 0 : 1;
    final int pb = b.label == 'العربية' ? 0 : 1;
    if (pa != pb) return pa - pb;
    return a.label.compareTo(b.label);
  });
  return out;
}

// ترتيب طبيعي للأسماء (حلقة 2 قبل حلقة 10)
int proNaturalCompare(String a, String b) {
  final RegExp re = RegExp(r'(\d+)|(\D+)');
  final List<String> pa = re.allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
  final List<String> pb = re.allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();
  final int n = pa.length < pb.length ? pa.length : pb.length;
  for (int i = 0; i < n; i++) {
    final String x = pa[i];
    final String y = pb[i];
    final int? nx = int.tryParse(x);
    final int? ny = int.tryParse(y);
    final int c = (nx != null && ny != null) ? nx.compareTo(ny) : x.compareTo(y);
    if (c != 0) return c;
  }
  return pa.length.compareTo(pb.length);
}

String _fmt(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final int h = d.inHours;
  final String m = two(d.inMinutes.remainder(60));
  final String s = two(d.inSeconds.remainder(60));
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

// ---------------------------------------------------------------------
// شاشة المشغل
// ---------------------------------------------------------------------
class ProPlayerScreen extends StatefulWidget {
  final List<ProPlayerItem> items;
  final int startIndex;
  final Color accentColor;
  final void Function(int index, int positionMs)? onPositionChanged;

  const ProPlayerScreen({
    Key? key,
    required this.items,
    this.startIndex = 0,
    required this.accentColor,
    this.onPositionChanged,
  }) : super(key: key);

  @override
  State<ProPlayerScreen> createState() => _ProPlayerScreenState();
}

class _ProPlayerScreenState extends State<ProPlayerScreen> {
  VideoPlayerController? _c;
  int _index = 0;
  bool _loading = true;
  String? _error;

  bool _controlsVisible = true;
  Timer? _hideTimer;
  bool _sheetOpen = false;
  bool _locked = false;
  BoxFit _fit = BoxFit.contain;
  double _speed = 1.0;
  double _speedBeforeBoost = 1.0;
  bool _boost = false;
  bool _landscape = true;

  double _brightness = 0.5;
  double _volume = 0.5;
  String _indicator = '';
  Timer? _indicatorTimer;

  double _dragAccum = 0;
  Duration _dragStartPos = Duration.zero;
  Duration? _seekPreview;
  double? _sliderDragMs;

  Offset _lastTapPos = Offset.zero;
  int _skipSide = 0;
  int _skipAccumSec = 0;
  Timer? _skipTimer;

  List<_SubSource> _subSources = <_SubSource>[];
  int _subIndex = -1;
  List<_Cue> _cues = <_Cue>[];
  int _cueHint = 0;
  String _subText = '';
  int _subDelayMs = 0;
  int _subSize = 1;
  bool _subBox = false;

  bool _ended = false;
  int _nextCountdown = 0;
  Timer? _nextTimer;

  Timer? _reportTimer;
  Timer? _sleepTimer;
  int _sleepMinutes = 0;

  Color get _accent => widget.accentColor;
  bool get _hasNext => _index < widget.items.length - 1;

  @override
  void initState() {
    super.initState();
    _index = widget.startIndex < 0
        ? 0
        : (widget.startIndex >= widget.items.length ? widget.items.length - 1 : widget.startIndex);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations(<DeviceOrientation>[
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    _native('keepScreenOn', true);
    _initLevels();
    _reportTimer = Timer.periodic(const Duration(seconds: 15), (_) => _reportPosition());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _openItem(_index);
    });
  }

  Future<dynamic> _native(String method, [dynamic args]) async {
    try {
      return await _playerNative.invokeMethod(method, args);
    } catch (_) {
      return null;
    }
  }

  Future<void> _initLevels() async {
    final dynamic b = await _native('getBrightness');
    final dynamic v = await _native('getVolume');
    if (!mounted) return;
    setState(() {
      if (b is num) _brightness = b.toDouble().clamp(0.05, 1.0).toDouble();
      if (v is num) _volume = v.toDouble().clamp(0.0, 1.0).toDouble();
    });
  }

  // -------------------------------------------------------------------
  // فتح عنصر (فيديو) من القائمة
  // -------------------------------------------------------------------
  Future<void> _openItem(int i) async {
    _reportPosition();
    _nextTimer?.cancel();
    final VideoPlayerController? old = _c;
    old?.removeListener(_onTick);
    if (mounted) {
      setState(() {
        _index = i;
        _c = null;
        _loading = true;
        _error = null;
        _ended = false;
        _nextCountdown = 0;
        _subText = '';
        _cues = <_Cue>[];
        _subSources = <_SubSource>[];
        _subIndex = -1;
        _cueHint = 0;
      });
    }
    if (old != null) {
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await old.dispose();
    }

    final ProPlayerItem item = widget.items[i];
    try {
      final File f = File(item.path);
      if (!await f.exists()) {
        throw Exception('الملف غير موجود على الجهاز');
      }
      final VideoPlayerController c = VideoPlayerController.file(f);
      await c.initialize();
      if (!mounted) {
        await c.dispose();
        return;
      }
      c.addListener(_onTick);
      final int dur = c.value.duration.inMilliseconds;
      if (item.startPositionMs > 5000 && item.startPositionMs < dur - 5000) {
        await c.seekTo(Duration(milliseconds: item.startPositionMs));
      }
      await c.setPlaybackSpeed(_speed);
      await c.setVolume(1.0);
      await c.play();
      if (!mounted) return;
      setState(() {
        _c = c;
        _loading = false;
      });
      _scheduleHide();
      _loadSubtitles(item);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _loadSubtitles(ProPlayerItem item) async {
    final List<_SubSource> found = await _findSubtitleSources(item);
    if (!mounted) return;
    setState(() => _subSources = found);
    if (found.isNotEmpty) {
      await _selectSubtitle(0);
    }
  }

  Future<void> _selectSubtitle(int idx) async {
    if (idx < 0 || idx >= _subSources.length) {
      setState(() {
        _subIndex = -1;
        _cues = <_Cue>[];
        _subText = '';
      });
      return;
    }
    try {
      final List<int> bytes = await File(_subSources[idx].path).readAsBytes();
      final List<_Cue> parsed = _parseSubtitles(_decodeSubtitleBytes(bytes));
      if (!mounted) return;
      setState(() {
        _subIndex = idx;
        _cues = parsed;
        _cueHint = 0;
        _subText = '';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _subIndex = -1;
        _cues = <_Cue>[];
      });
    }
  }

  void _onTick() {
    final VideoPlayerController? c = _c;
    if (c == null || !mounted) return;
    final VideoPlayerValue v = c.value;

    if (v.hasError && _error == null) {
      setState(() => _error = v.errorDescription ?? 'تعذّر تشغيل هذا الفيديو');
      return;
    }

    String found = '';
    if (_cues.isNotEmpty) {
      final Duration pos = v.position - Duration(milliseconds: _subDelayMs);
      int h = _cueHint;
      if (h >= _cues.length) h = _cues.length - 1;
      while (h > 0 && _cues[h].start > pos) {
        h--;
      }
      while (h < _cues.length - 1 && _cues[h + 1].start <= pos) {
        h++;
      }
      _cueHint = h;
      if (pos >= _cues[h].start && pos <= _cues[h].end) found = _cues[h].text;
    }
    if (found != _subText) _subText = found;

    final int durMs = v.duration.inMilliseconds;
    if (!_ended && durMs > 0 && v.position >= v.duration && !v.isPlaying) {
      _ended = true;
      _onEnded();
    }
    setState(() {});
  }

  void _onEnded() {
    _reportPosition();
    if (_hasNext) {
      _nextCountdown = 8;
      _nextTimer?.cancel();
      _nextTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) {
          t.cancel();
          return;
        }
        setState(() => _nextCountdown--);
        if (_nextCountdown <= 0) {
          t.cancel();
          _openItem(_index + 1);
        }
      });
    } else {
      setState(() => _controlsVisible = true);
    }
  }

  void _reportPosition() {
    final VideoPlayerController? c = _c;
    if (c == null || !c.value.isInitialized) return;
    int ms = c.value.position.inMilliseconds;
    final int d = c.value.duration.inMilliseconds;
    if (d > 0 && ms > d - 5000) ms = 0;
    widget.onPositionChanged?.call(_index, ms);
  }

  // -------------------------------------------------------------------
  // التحكم
  // -------------------------------------------------------------------
  void _scheduleHide() {
    _hideTimer?.cancel();
    if (!_controlsVisible || _sheetOpen) return;
    _hideTimer = Timer(const Duration(milliseconds: 3800), () {
      final VideoPlayerController? c = _c;
      if (mounted && c != null && c.value.isPlaying && !_sheetOpen) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _toggleControls() {
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _scheduleHide();
  }

  void _togglePlay() {
    final VideoPlayerController? c = _c;
    if (c == null) return;
    if (_ended) {
      _ended = false;
      _nextTimer?.cancel();
      c.seekTo(Duration.zero);
      c.play();
    } else if (c.value.isPlaying) {
      c.pause();
    } else {
      c.play();
    }
    setState(() {});
    _scheduleHide();
  }

  void _seekBy(int seconds) {
    final VideoPlayerController? c = _c;
    if (c == null) return;
    Duration t = c.value.position + Duration(seconds: seconds);
    if (t < Duration.zero) t = Duration.zero;
    if (t > c.value.duration) t = c.value.duration;
    c.seekTo(t);
  }

  Future<void> _setSpeed(double s) async {
    _speed = s;
    await _c?.setPlaybackSpeed(s);
    if (mounted) setState(() {});
  }

  void _showIndicator(String kind) {
    _indicator = kind;
    _indicatorTimer?.cancel();
    _indicatorTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _indicator = '');
    });
  }

  void _onDoubleTap() {
    if (_locked || _c == null) return;
    final double w = MediaQuery.of(context).size.width;
    final int side = _lastTapPos.dx > w / 2 ? 1 : -1;
    if (side == _skipSide) {
      _skipAccumSec += 10;
    } else {
      _skipSide = side;
      _skipAccumSec = 10;
    }
    _seekBy(side * 10);
    _skipTimer?.cancel();
    _skipTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) {
        setState(() {
          _skipSide = 0;
          _skipAccumSec = 0;
        });
      }
    });
    setState(() {});
  }

  // -------------------------------------------------------------------
  // النوافذ السفلية
  // -------------------------------------------------------------------
  Future<void> _showSheet(Widget Function(BuildContext ctx, StateSetter setSheet) builder) async {
    _sheetOpen = true;
    _hideTimer?.cancel();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF14141C),
      constraints: const BoxConstraints(maxWidth: 560),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (BuildContext ctx) {
        return StatefulBuilder(
          builder: (BuildContext ctx2, StateSetter setSheet) {
            return SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx2).size.height * 0.85),
                child: builder(ctx2, setSheet),
              ),
            );
          },
        );
      },
    );
    _sheetOpen = false;
    if (mounted) _scheduleHide();
  }

  Widget _sheetTitle(String t, IconData icon) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
      child: Row(
        children: <Widget>[
          Icon(icon, color: _accent, size: 20),
          const SizedBox(width: 10),
          Text(t, style: GoogleFonts.cairo(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
        ],
      ),
    );
  }

  void _openSpeedSheet() {
    const List<double> speeds = <double>[0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0];
    _showSheet((ctx, setSheet) {
      return SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _sheetTitle('سرعة التشغيل', Icons.speed_rounded),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 22),
              child: Wrap(
                spacing: 10,
                runSpacing: 10,
                children: speeds.map((double s) {
                  final bool sel = (_speed - s).abs() < 0.001;
                  return ChoiceChip(
                    label: Text(s == 1.0 ? 'عادية' : '${s}x', style: GoogleFonts.cairo(fontWeight: FontWeight.bold, color: sel ? Colors.black : Colors.white)),
                    selected: sel,
                    selectedColor: _accent,
                    backgroundColor: Colors.white10,
                    onSelected: (_) {
                      _setSpeed(s);
                      setSheet(() {});
                    },
                  );
                }).toList(),
              ),
            ),
          ],
        ),
      );
    });
  }

  void _openSubtitleSheet() {
    _showSheet((ctx, setSheet) {
      return SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _sheetTitle('الترجمة', Icons.closed_caption_rounded),
            ListTile(
              dense: true,
              title: Text('إيقاف الترجمة', style: GoogleFonts.cairo(color: Colors.white)),
              trailing: _subIndex == -1 ? Icon(Icons.check_circle_rounded, color: _accent) : null,
              onTap: () async {
                await _selectSubtitle(-1);
                setSheet(() {});
              },
            ),
            for (int i = 0; i < _subSources.length; i++)
              ListTile(
                dense: true,
                title: Text(_subSources[i].label, style: GoogleFonts.cairo(color: Colors.white)),
                subtitle: Text(_subSources[i].path.split('/').last, maxLines: 1, overflow: TextOverflow.ellipsis, style: GoogleFonts.cairo(fontSize: 11, color: Colors.white38)),
                trailing: _subIndex == i ? Icon(Icons.check_circle_rounded, color: _accent) : null,
                onTap: () async {
                  await _selectSubtitle(i);
                  setSheet(() {});
                },
              ),
            if (_subSources.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Text(
                  'لم يتم العثور على ملف ترجمة. ضع ملف .srt أو .vtt بنفس اسم الفيديو في نفس المجلد.',
                  style: GoogleFonts.cairo(fontSize: 12, color: Colors.white54, height: 1.6),
                ),
              ),
            const Divider(color: Colors.white12, height: 24),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text('حجم الخط', style: GoogleFonts.cairo(fontSize: 13, color: Colors.white70)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
              child: Wrap(
                spacing: 10,
                children: <Widget>[
                  for (int i = 0; i < 3; i++)
                    ChoiceChip(
                      label: Text(<String>['صغير', 'متوسط', 'كبير'][i], style: GoogleFonts.cairo(fontWeight: FontWeight.bold, color: _subSize == i ? Colors.black : Colors.white)),
                      selected: _subSize == i,
                      selectedColor: _accent,
                      backgroundColor: Colors.white10,
                      onSelected: (_) {
                        setState(() => _subSize = i);
                        setSheet(() {});
                      },
                    ),
                ],
              ),
            ),
            SwitchListTile(
              dense: true,
              activeColor: _accent,
              title: Text('خلفية داكنة خلف النص', style: GoogleFonts.cairo(color: Colors.white)),
              value: _subBox,
              onChanged: (bool v) {
                setState(() => _subBox = v);
                setSheet(() {});
              },
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 22),
              child: Row(
                children: <Widget>[
                  Text('توقيت الترجمة', style: GoogleFonts.cairo(fontSize: 13, color: Colors.white70)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.remove_circle_outline_rounded, color: Colors.white),
                    onPressed: () {
                      setState(() => _subDelayMs -= 500);
                      setSheet(() {});
                    },
                  ),
                  SizedBox(
                    width: 70,
                    child: Text(
                      '${(_subDelayMs / 1000).toStringAsFixed(1)} ث',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.cairo(fontWeight: FontWeight.bold, color: _accent),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.add_circle_outline_rounded, color: Colors.white),
                    onPressed: () {
                      setState(() => _subDelayMs += 500);
                      setSheet(() {});
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    });
  }

  void _openEpisodesSheet() {
    _showSheet((ctx, setSheet) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _sheetTitle('قائمة التشغيل (${widget.items.length})', Icons.video_library_rounded),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: widget.items.length,
              itemBuilder: (BuildContext c, int i) {
                final bool cur = i == _index;
                return ListTile(
                  dense: true,
                  leading: Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: cur ? _accent : Colors.white10,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: cur
                        ? const Icon(Icons.play_arrow_rounded, color: Colors.black, size: 20)
                        : Text('${i + 1}', style: GoogleFonts.cairo(fontWeight: FontWeight.bold, color: Colors.white70)),
                  ),
                  title: Text(
                    widget.items[i].title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.cairo(fontSize: 13, fontWeight: cur ? FontWeight.bold : FontWeight.normal, color: cur ? _accent : Colors.white),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    if (!cur) _openItem(i);
                  },
                );
              },
            ),
          ),
          const SizedBox(height: 12),
        ],
      );
    });
  }

  void _openMoreSheet() {
    _showSheet((ctx, setSheet) {
      return SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _sheetTitle('خيارات إضافية', Icons.tune_rounded),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text('أبعاد الصورة', style: GoogleFonts.cairo(fontSize: 13, color: Colors.white70)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
              child: Wrap(
                spacing: 10,
                children: <Widget>[
                  _fitChip('أصلية', BoxFit.contain, setSheet),
                  _fitChip('ملء الشاشة', BoxFit.cover, setSheet),
                  _fitChip('تمديد', BoxFit.fill, setSheet),
                ],
              ),
            ),
            const Divider(color: Colors.white12, height: 24),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(_sleepMinutes > 0 ? 'مؤقت النوم: بعد $_sleepMinutes دقيقة' : 'مؤقت النوم', style: GoogleFonts.cairo(fontSize: 13, color: Colors.white70)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
              child: Wrap(
                spacing: 10,
                runSpacing: 8,
                children: <Widget>[
                  for (final int m in <int>[0, 15, 30, 60, 90])
                    ChoiceChip(
                      label: Text(m == 0 ? 'إيقاف' : '$m د', style: GoogleFonts.cairo(fontWeight: FontWeight.bold, color: _sleepMinutes == m ? Colors.black : Colors.white)),
                      selected: _sleepMinutes == m,
                      selectedColor: _accent,
                      backgroundColor: Colors.white10,
                      onSelected: (_) {
                        _setSleepTimer(m);
                        setSheet(() {});
                      },
                    ),
                ],
              ),
            ),
            const Divider(color: Colors.white12, height: 24),
            ListTile(
              dense: true,
              leading: Icon(Icons.picture_in_picture_alt_rounded, color: _accent),
              title: Text('نافذة عائمة (PiP)', style: GoogleFonts.cairo(color: Colors.white)),
              onTap: () {
                Navigator.pop(ctx);
                _native('enterPiP');
              },
            ),
            ListTile(
              dense: true,
              leading: Icon(Icons.open_in_new_rounded, color: _accent),
              title: Text('فتح بمشغل خارجي', style: GoogleFonts.cairo(color: Colors.white)),
              onTap: () {
                Navigator.pop(ctx);
                OpenFilex.open(widget.items[_index].path);
              },
            ),
            const SizedBox(height: 12),
          ],
        ),
      );
    });
  }

  Widget _fitChip(String label, BoxFit fit, StateSetter setSheet) {
    final bool sel = _fit == fit;
    return ChoiceChip(
      label: Text(label, style: GoogleFonts.cairo(fontWeight: FontWeight.bold, color: sel ? Colors.black : Colors.white)),
      selected: sel,
      selectedColor: _accent,
      backgroundColor: Colors.white10,
      onSelected: (_) {
        setState(() => _fit = fit);
        setSheet(() {});
      },
    );
  }

  void _setSleepTimer(int minutes) {
    _sleepTimer?.cancel();
    setState(() => _sleepMinutes = minutes);
    if (minutes <= 0) return;
    _sleepTimer = Timer(Duration(minutes: minutes), () {
      _c?.pause();
      if (mounted) setState(() => _sleepMinutes = 0);
    });
  }

  Future<void> _toggleOrientation() async {
    _landscape = !_landscape;
    if (_landscape) {
      await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      await SystemChrome.setPreferredOrientations(<DeviceOrientation>[DeviceOrientation.portraitUp]);
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _indicatorTimer?.cancel();
    _skipTimer?.cancel();
    _nextTimer?.cancel();
    _reportTimer?.cancel();
    _sleepTimer?.cancel();
    _reportPosition();
    final VideoPlayerController? c = _c;
    c?.removeListener(_onTick);
    c?.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    _native('keepScreenOn', false);
    _native('resetBrightness');
    super.dispose();
  }

  // -------------------------------------------------------------------
  // البناء
  // -------------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    final Size size = MediaQuery.of(context).size;
    final VideoPlayerController? c = _c;
    final bool ready = c != null && c.value.isInitialized;

    return PopScope(
      canPop: !_locked,
      onPopInvokedWithResult: (bool didPop, dynamic result) {
        if (!didPop && _locked) setState(() => _controlsVisible = true);
      },
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              if (ready) _buildVideo(c!),
              if (_loading) Center(child: CircularProgressIndicator(color: _accent)),
              _buildGestureLayer(size),
              if (ready) _buildSubtitle(),
              if (_error != null) _buildError(),
              if (ready) _buildSkipFeedback(size),
              if (ready && _seekPreview != null) _buildSeekPreview(),
              if (_indicator.isNotEmpty) _buildLevelIndicator(),
              if (_boost) _buildBoostChip(),
              if (ready && _ended && _hasNext && _nextCountdown > 0) _buildUpNext(),
              if (ready && !_locked) _buildControls(c!),
              if (ready && _locked) _buildLockedOverlay(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVideo(VideoPlayerController c) {
    final Size vs = c.value.size;
    if (vs.width <= 0 || vs.height <= 0) {
      return const Center(child: Icon(Icons.music_note_rounded, color: Colors.white24, size: 96));
    }
    return SizedBox.expand(
      child: FittedBox(
        fit: _fit,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(width: vs.width, height: vs.height, child: VideoPlayer(c)),
      ),
    );
  }

  Widget _buildGestureLayer(Size size) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (_locked) {
          setState(() => _controlsVisible = !_controlsVisible);
          if (_controlsVisible) _scheduleHide();
        } else {
          _toggleControls();
        }
      },
      onDoubleTapDown: (TapDownDetails d) => _lastTapPos = d.localPosition,
      onDoubleTap: _onDoubleTap,
      onLongPressStart: (_) {
        final VideoPlayerController? c = _c;
        if (_locked || c == null) return;
        _speedBeforeBoost = _speed;
        c.setPlaybackSpeed(2.0);
        setState(() => _boost = true);
      },
      onLongPressEnd: (_) {
        if (!_boost) return;
        _c?.setPlaybackSpeed(_speedBeforeBoost);
        setState(() => _boost = false);
      },
      onHorizontalDragStart: (_) {
        final VideoPlayerController? c = _c;
        if (_locked || c == null) return;
        _dragStartPos = c.value.position;
        _dragAccum = 0;
      },
      onHorizontalDragUpdate: (DragUpdateDetails d) {
        final VideoPlayerController? c = _c;
        if (_locked || c == null) return;
        _dragAccum += d.delta.dx;
        Duration t = _dragStartPos + Duration(milliseconds: (_dragAccum * 1000 / 6).round());
        if (t < Duration.zero) t = Duration.zero;
        if (t > c.value.duration) t = c.value.duration;
        setState(() => _seekPreview = t);
      },
      onHorizontalDragEnd: (_) {
        final Duration? t = _seekPreview;
        if (t != null) _c?.seekTo(t);
        setState(() => _seekPreview = null);
      },
      onVerticalDragUpdate: (DragUpdateDetails d) {
        if (_locked || _c == null) return;
        final double delta = -d.delta.dy / (size.height * 0.7);
        final bool right = d.localPosition.dx > size.width / 2;
        if (right) {
          _volume = (_volume + delta).clamp(0.0, 1.0).toDouble();
          _native('setVolume', _volume);
          setState(() => _showIndicator('volume'));
        } else {
          _brightness = (_brightness + delta).clamp(0.05, 1.0).toDouble();
          _native('setBrightness', _brightness);
          setState(() => _showIndicator('brightness'));
        }
      },
      child: const SizedBox.expand(),
    );
  }

  Widget _buildSubtitle() {
    if (_subText.isEmpty) return const SizedBox.shrink();
    final double fs = <double>[15, 19, 25][_subSize];
    return AnimatedPositioned(
      duration: const Duration(milliseconds: 200),
      left: 24,
      right: 24,
      bottom: (_controlsVisible && !_locked) ? 112 : 30,
      child: IgnorePointer(
        child: Center(
          child: Container(
            padding: _subBox ? const EdgeInsets.symmetric(horizontal: 12, vertical: 5) : EdgeInsets.zero,
            decoration: BoxDecoration(
              color: _subBox ? Colors.black.withOpacity(0.7) : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Text(
                _subText,
                textAlign: TextAlign.center,
                style: GoogleFonts.cairo(
                  fontSize: fs,
                  height: 1.35,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                  shadows: const <Shadow>[
                    Shadow(color: Colors.black, blurRadius: 4, offset: Offset(1, 1)),
                    Shadow(color: Colors.black, blurRadius: 4, offset: Offset(-1, -1)),
                    Shadow(color: Colors.black, blurRadius: 6, offset: Offset(0, 0)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildError() {
    return Container(
      color: Colors.black87,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(Icons.error_outline_rounded, color: Colors.redAccent, size: 54),
          const SizedBox(height: 14),
          Text('تعذّر تشغيل الفيديو', style: GoogleFonts.cairo(fontSize: 17, fontWeight: FontWeight.bold, color: Colors.white)),
          const SizedBox(height: 8),
          Text(
            _error ?? '',
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: GoogleFonts.cairo(fontSize: 12, color: Colors.white54),
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 12,
            children: <Widget>[
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: _accent, foregroundColor: Colors.black),
                onPressed: () => OpenFilex.open(widget.items[_index].path),
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: Text('فتح بمشغل خارجي', style: GoogleFonts.cairo(fontWeight: FontWeight.bold)),
              ),
              OutlinedButton(
                onPressed: () => Navigator.pop(context),
                child: Text('رجوع', style: GoogleFonts.cairo(color: Colors.white)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSkipFeedback(Size size) {
    if (_skipSide == 0) return const SizedBox.shrink();
    final bool right = _skipSide > 0;
    return Positioned(
      top: 0,
      bottom: 0,
      left: right ? null : 0,
      right: right ? 0 : null,
      width: size.width * 0.38,
      child: IgnorePointer(
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.10),
            borderRadius: BorderRadius.horizontal(
              left: right ? const Radius.circular(200) : Radius.zero,
              right: right ? Radius.zero : const Radius.circular(200),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(right ? Icons.fast_forward_rounded : Icons.fast_rewind_rounded, color: Colors.white, size: 38),
              const SizedBox(height: 4),
              Text('$_skipAccumSec ثانية', style: GoogleFonts.cairo(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSeekPreview() {
    final VideoPlayerController? c = _c;
    final Duration t = _seekPreview!;
    final int diff = c == null ? 0 : (t - c.value.position).inSeconds;
    return Center(
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
          decoration: BoxDecoration(color: Colors.black.withOpacity(0.75), borderRadius: BorderRadius.circular(16)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(_fmt(t), style: GoogleFonts.cairo(fontSize: 26, fontWeight: FontWeight.bold, color: Colors.white)),
              Text('${diff >= 0 ? '+' : ''}$diff ثانية', style: GoogleFonts.cairo(fontSize: 12, color: _accent)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLevelIndicator() {
    final bool isVol = _indicator == 'volume';
    final double value = isVol ? _volume : _brightness;
    final IconData icon = isVol
        ? (_volume <= 0.001 ? Icons.volume_off_rounded : (_volume < 0.5 ? Icons.volume_down_rounded : Icons.volume_up_rounded))
        : Icons.brightness_6_rounded;
    return Positioned(
      top: 0,
      bottom: 0,
      left: isVol ? null : 34,
      right: isVol ? 34 : null,
      child: IgnorePointer(
        child: Center(
          child: Container(
            width: 46,
            height: 190,
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(color: Colors.black.withOpacity(0.65), borderRadius: BorderRadius.circular(24)),
            child: Column(
              children: <Widget>[
                Icon(icon, color: Colors.white, size: 22),
                const SizedBox(height: 8),
                Expanded(
                  child: Container(
                    width: 6,
                    alignment: Alignment.bottomCenter,
                    decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(3)),
                    child: FractionallySizedBox(
                      heightFactor: value.clamp(0.0, 1.0).toDouble(),
                      child: Container(decoration: BoxDecoration(color: _accent, borderRadius: BorderRadius.circular(3))),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text('${(value * 100).round()}', style: GoogleFonts.cairo(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBoostChip() {
    return Positioned(
      top: 22,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(color: Colors.black.withOpacity(0.7), borderRadius: BorderRadius.circular(20)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(Icons.fast_forward_rounded, color: _accent, size: 18),
                const SizedBox(width: 6),
                Text('سرعة 2x', style: GoogleFonts.cairo(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildUpNext() {
    final ProPlayerItem next = widget.items[_index + 1];
    return Positioned(
      right: 24,
      bottom: 96,
      child: Container(
        width: 270,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFF1A1A24).withOpacity(0.96),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white12),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('التالي خلال $_nextCountdown ث', style: GoogleFonts.cairo(fontSize: 11, color: _accent, fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text(next.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: GoogleFonts.cairo(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
                    onPressed: () {
                      _nextTimer?.cancel();
                      _openItem(_index + 1);
                    },
                    child: Text('تشغيل الآن', style: GoogleFonts.cairo(fontWeight: FontWeight.bold, fontSize: 12)),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: () {
                    _nextTimer?.cancel();
                    setState(() => _nextCountdown = 0);
                  },
                  child: Text('إلغاء', style: GoogleFonts.cairo(fontSize: 12, color: Colors.white)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLockedOverlay() {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 28,
      child: AnimatedOpacity(
        opacity: _controlsVisible ? 1 : 0,
        duration: const Duration(milliseconds: 200),
        child: IgnorePointer(
          ignoring: !_controlsVisible,
          child: Center(
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black, shape: const StadiumBorder()),
              onPressed: () => setState(() {
                _locked = false;
                _controlsVisible = true;
                _scheduleHide();
              }),
              icon: const Icon(Icons.lock_open_rounded, size: 18),
              label: Text('فتح القفل', style: GoogleFonts.cairo(fontWeight: FontWeight.bold)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _circleBtn(IconData icon, double size, VoidCallback onTap, {Color color = Colors.white}) {
    return IconButton(
      iconSize: size,
      padding: const EdgeInsets.all(10),
      color: color,
      icon: Icon(icon),
      onPressed: () {
        onTap();
        _scheduleHide();
      },
    );
  }

  Widget _bottomAction(IconData icon, String label, VoidCallback onTap, {bool active = false}) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 22, color: active ? _accent : Colors.white),
            const SizedBox(height: 3),
            Text(label, style: GoogleFonts.cairo(fontSize: 10.5, fontWeight: FontWeight.w600, color: active ? _accent : Colors.white70)),
          ],
        ),
      ),
    );
  }

  Widget _buildSeekBar(VideoPlayerController c) {
    final double dur = c.value.duration.inMilliseconds.toDouble();
    final double max = dur > 0 ? dur : 1.0;
    final double pos = (_sliderDragMs ?? c.value.position.inMilliseconds.toDouble()).clamp(0.0, max).toDouble();
    double buffered = 0;
    if (c.value.buffered.isNotEmpty) {
      buffered = c.value.buffered.last.end.inMilliseconds.toDouble();
    }
    return SizedBox(
      height: 30,
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: (buffered / max).clamp(0.0, 1.0).toDouble(),
                minHeight: 4,
                backgroundColor: Colors.white24,
                valueColor: const AlwaysStoppedAnimation<Color>(Colors.white38),
              ),
            ),
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              activeTrackColor: _accent,
              inactiveTrackColor: Colors.transparent,
              thumbColor: _accent,
              overlayColor: _accent.withOpacity(0.2),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            ),
            child: Slider(
              min: 0,
              max: max,
              value: pos,
              onChangeStart: (_) => _hideTimer?.cancel(),
              onChanged: (double v) => setState(() => _sliderDragMs = v),
              onChangeEnd: (double v) async {
                await c.seekTo(Duration(milliseconds: v.round()));
                if (mounted) setState(() => _sliderDragMs = null);
                _scheduleHide();
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildControls(VideoPlayerController c) {
    final bool playing = c.value.isPlaying;
    final bool buffering = c.value.isBuffering && !playing;
    final Duration pos = Duration(milliseconds: (_sliderDragMs ?? c.value.position.inMilliseconds.toDouble()).round());
    final Duration remaining = c.value.duration - pos;
    final ProPlayerItem item = widget.items[_index];

    return AnimatedOpacity(
      opacity: _controlsVisible ? 1 : 0,
      duration: const Duration(milliseconds: 220),
      child: IgnorePointer(
        ignoring: !_controlsVisible,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[Colors.black.withOpacity(0.78), Colors.transparent, Colors.transparent, Colors.black.withOpacity(0.85)],
                    stops: const <double>[0.0, 0.28, 0.6, 1.0],
                  ),
                ),
              ),
            ),
            // الشريط العلوي
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
                  child: Row(
                    children: <Widget>[
                      _circleBtn(Icons.arrow_back_rounded, 26, () => Navigator.maybePop(context)),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: GoogleFonts.cairo(fontSize: 14.5, fontWeight: FontWeight.bold, color: Colors.white)),
                            if (widget.items.length > 1)
                              Text('${_index + 1} / ${widget.items.length}', style: GoogleFonts.cairo(fontSize: 11, color: Colors.white60)),
                          ],
                        ),
                      ),
                      _circleBtn(_landscape ? Icons.stay_current_portrait_rounded : Icons.stay_current_landscape_rounded, 22, _toggleOrientation),
                      _circleBtn(Icons.more_vert_rounded, 24, _openMoreSheet),
                    ],
                  ),
                ),
              ),
            ),
            // أزرار الوسط
            Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _circleBtn(Icons.replay_10_rounded, 44, () => _seekBy(-10)),
                  const SizedBox(width: 22),
                  SizedBox(
                    width: 76,
                    height: 76,
                    child: buffering
                        ? Center(child: CircularProgressIndicator(color: _accent))
                        : IconButton(
                            iconSize: 66,
                            padding: EdgeInsets.zero,
                            color: Colors.white,
                            icon: Icon(_ended ? Icons.replay_rounded : (playing ? Icons.pause_rounded : Icons.play_arrow_rounded)),
                            onPressed: _togglePlay,
                          ),
                  ),
                  const SizedBox(width: 22),
                  _circleBtn(Icons.forward_10_rounded, 44, () => _seekBy(10)),
                ],
              ),
            ),
            // الشريط السفلي
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(child: _buildSeekBar(c)),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 62,
                            child: Text(
                              '-${_fmt(remaining < Duration.zero ? Duration.zero : remaining)}',
                              textAlign: TextAlign.right,
                              style: GoogleFonts.cairo(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white),
                            ),
                          ),
                        ],
                      ),
                      Wrap(
                        alignment: WrapAlignment.center,
                        children: <Widget>[
                          _bottomAction(Icons.lock_outline_rounded, 'قفل', () => setState(() => _locked = true)),
                          _bottomAction(Icons.speed_rounded, _speed == 1.0 ? 'السرعة' : '${_speed}x', _openSpeedSheet, active: _speed != 1.0),
                          if (widget.items.length > 1) _bottomAction(Icons.video_library_outlined, 'القائمة', _openEpisodesSheet),
                          _bottomAction(Icons.closed_caption_outlined, 'الترجمة', _openSubtitleSheet, active: _subIndex >= 0),
                          _bottomAction(Icons.aspect_ratio_rounded, 'الأبعاد', () {
                            setState(() {
                              _fit = _fit == BoxFit.contain ? BoxFit.cover : (_fit == BoxFit.cover ? BoxFit.fill : BoxFit.contain);
                            });
                          }),
                          if (_hasNext) _bottomAction(Icons.skip_next_rounded, 'التالي', () => _openItem(_index + 1)),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
