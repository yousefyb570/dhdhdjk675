// شاشة التورنت: إضافة (Magnet / ملف .torrent)، اختيار الملفات، متابعة التحميل
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:open_filex/open_filex.dart';

import 'pro_player.dart';
import 'torrent_manager.dart';

const Color _kPanel = Color(0xFF0D1322);

String _cleanTorrentError(Object e) {
  String msg = e.toString();
  if (e is PlatformException) {
    msg = (e.message ?? e.code).toString();
  }
  if (msg.contains('meta_timeout')) {
    return 'انتهت مهلة جلب بيانات التورنت. تأكد من الاتصال وأن للرابط مصادر نشطة ثم أعد المحاولة.';
  }
  if (msg.contains('expired')) return 'انتهت صلاحية هذه الجلسة، أعد إضافة التورنت.';
  return msg.replaceFirst('Exception: ', '');
}

/// يفتح مسار الإضافة الكامل: جلب البيانات ثم نافذة اختيار الملفات ثم بدء التحميل
Future<void> showAddTorrentFlow(
  BuildContext context, {
  required String source,
  required String savePath,
  required Color accent,
}) async {
  final TorrentManager mgr = TorrentManager.instance;
  String src = source.trim();
  if (RegExp(r'^[0-9a-fA-F]{40}$').hasMatch(src)) {
    src = 'magnet:?xt=urn:btih:$src';
  }
  bool cancelled = false;
  final bool isMagnet = src.startsWith('magnet:');

  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext ctx) {
      return AlertDialog(
        backgroundColor: _kPanel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        content: Row(
          children: <Widget>[
            CircularProgressIndicator(color: accent),
            const SizedBox(width: 18),
            Expanded(
              child: Text(
                isMagnet ? 'جارٍ جلب بيانات التورنت من الشبكة...\nقد يستغرق حتى دقيقة' : 'جارٍ قراءة ملف التورنت...',
                style: GoogleFonts.cairo(fontSize: 13, height: 1.5),
              ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () {
              cancelled = true;
              Navigator.of(ctx).pop();
            },
            child: Text('إلغاء', style: GoogleFonts.cairo(color: Colors.grey)),
          ),
        ],
      );
    },
  );

  TorrentMeta? meta;
  String? errorText;
  try {
    if (src.startsWith('http://') || src.startsWith('https://')) {
      final String? path = await mgr.downloadTorrentFile(src);
      if (path == null) throw Exception('تعذّر تحميل ملف التورنت من الرابط');
      src = path;
    }
    meta = await mgr.inspect(src);
  } catch (e) {
    errorText = _cleanTorrentError(e);
  }

  if (cancelled) return;
  if (!context.mounted) return;
  Navigator.of(context, rootNavigator: true).pop();

  if (meta == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(errorText ?? 'تعذّر قراءة التورنت', style: GoogleFonts.cairo())),
    );
    return;
  }
  await showTorrentFilesSheet(context, meta: meta, savePath: savePath, accent: accent);
}

Future<void> showTorrentFilesSheet(
  BuildContext context, {
  required TorrentMeta meta,
  required String savePath,
  required Color accent,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: _kPanel,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (BuildContext ctx) => _FilesSelectionSheet(meta: meta, savePath: savePath, accent: accent),
  );
}

class _FilesSelectionSheet extends StatefulWidget {
  final TorrentMeta meta;
  final String savePath;
  final Color accent;

  const _FilesSelectionSheet({required this.meta, required this.savePath, required this.accent});

  @override
  State<_FilesSelectionSheet> createState() => _FilesSelectionSheetState();
}

class _FilesSelectionSheetState extends State<_FilesSelectionSheet> {
  late final List<TorrentFileEntry> _files;
  String _query = '';
  bool _starting = false;

  @override
  void initState() {
    super.initState();
    _files = widget.meta.files;
    for (final TorrentFileEntry f in _files) {
      f.selected = true;
    }
  }

  int get _selectedCount => _files.where((TorrentFileEntry f) => f.selected).length;
  int get _selectedSize => _files.where((TorrentFileEntry f) => f.selected).fold<int>(0, (int a, TorrentFileEntry f) => a + f.size);

  void _selectOnlyLargest() {
    if (_files.isEmpty) return;
    TorrentFileEntry best = _files.first;
    for (final TorrentFileEntry f in _files) {
      if (f.size > best.size) best = f;
    }
    setState(() {
      for (final TorrentFileEntry f in _files) {
        f.selected = identical(f, best);
      }
    });
  }

  Future<void> _start() async {
    final List<int> sel = _files.where((TorrentFileEntry f) => f.selected).map((TorrentFileEntry f) => f.index).toList();
    if (sel.isEmpty) return;
    setState(() => _starting = true);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final NavigatorState nav = Navigator.of(context);
    try {
      await TorrentManager.instance.start(widget.meta, sel, widget.savePath);
      nav.pop();
      messenger.showSnackBar(
        SnackBar(content: Text('بدأ تحميل التورنت (${sel.length} ملف)', style: GoogleFonts.cairo())),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _starting = false);
      messenger.showSnackBar(
        SnackBar(content: Text(_cleanTorrentError(e), style: GoogleFonts.cairo())),
      );
    }
  }

  Widget _chip(String label, IconData icon, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: ActionChip(
        backgroundColor: Colors.white10,
        side: BorderSide.none,
        avatar: Icon(icon, size: 16, color: widget.accent),
        label: Text(label, style: GoogleFonts.cairo(fontSize: 11.5, fontWeight: FontWeight.bold)),
        onPressed: onTap,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final double height = MediaQuery.of(context).size.height * 0.88;
    final String q = _query.toLowerCase();
    final List<TorrentFileEntry> visible =
        q.isEmpty ? _files : _files.where((TorrentFileEntry f) => f.path.toLowerCase().contains(q)).toList();

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SizedBox(
          height: height,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Center(
                child: Container(
                  margin: const EdgeInsets.only(top: 10, bottom: 8),
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 2),
                child: Text(
                  widget.meta.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.cairo(fontSize: 15, fontWeight: FontWeight.bold),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: Text(
                  '${_files.length} ملف  •  ${torrentFmtBytes(widget.meta.totalSize)}',
                  style: GoogleFonts.cairo(fontSize: 12, color: Colors.grey[400]),
                ),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: <Widget>[
                    _chip('تحديد الكل', Icons.select_all_rounded, () => setState(() {
                          for (final TorrentFileEntry f in _files) {
                            f.selected = true;
                          }
                        })),
                    _chip('إلغاء الكل', Icons.deselect_rounded, () => setState(() {
                          for (final TorrentFileEntry f in _files) {
                            f.selected = false;
                          }
                        })),
                    _chip('الفيديو فقط', Icons.movie_rounded, () => setState(() {
                          for (final TorrentFileEntry f in _files) {
                            f.selected = f.isVideo;
                          }
                        })),
                    _chip('أكبر ملف فقط', Icons.looks_one_rounded, _selectOnlyLargest),
                  ],
                ),
              ),
              if (_files.length > 6)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: TextField(
                    onChanged: (String v) => setState(() => _query = v),
                    style: GoogleFonts.cairo(fontSize: 13),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'ابحث داخل الملفات...',
                      hintStyle: GoogleFonts.cairo(fontSize: 12, color: Colors.grey),
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      filled: true,
                      fillColor: Colors.white10,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                    ),
                  ),
                ),
              const SizedBox(height: 6),
              Expanded(
                child: ListView.builder(
                  itemCount: visible.length,
                  itemBuilder: (BuildContext c, int i) {
                    final TorrentFileEntry f = visible[i];
                    return CheckboxListTile(
                      dense: true,
                      value: f.selected,
                      activeColor: widget.accent,
                      controlAffinity: ListTileControlAffinity.leading,
                      onChanged: (bool? v) => setState(() => f.selected = v ?? false),
                      secondary: Icon(f.isVideo ? Icons.movie_creation_outlined : Icons.insert_drive_file_outlined, color: Colors.white38, size: 22),
                      title: Text(
                        f.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textDirection: TextDirection.ltr,
                        textAlign: TextAlign.left,
                        style: GoogleFonts.cairo(fontSize: 12.5),
                      ),
                      subtitle: Text(torrentFmtBytes(f.size), style: GoogleFonts.cairo(fontSize: 11, color: Colors.grey[500])),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                child: SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: widget.accent,
                      foregroundColor: Colors.black,
                      disabledBackgroundColor: Colors.white12,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    onPressed: (_selectedCount == 0 || _starting) ? null : _start,
                    icon: _starting
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                        : const Icon(Icons.download_rounded),
                    label: Text(
                      _selectedCount == 0 ? 'اختر ملفاً واحداً على الأقل' : 'ابدأ التحميل ($_selectedCount ملف • ${torrentFmtBytes(_selectedSize)})',
                      style: GoogleFonts.cairo(fontWeight: FontWeight.bold, fontSize: 13.5),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------
// الشاشة الرئيسية للتورنت (تبويب في التطبيق)
// ---------------------------------------------------------------------
class TorrentScreen extends StatefulWidget {
  final Color accentColor;
  final String savePath;
  final Color bgColor;
  final Color cardColor;

  const TorrentScreen({
    Key? key,
    required this.accentColor,
    required this.savePath,
    required this.bgColor,
    required this.cardColor,
  }) : super(key: key);

  @override
  State<TorrentScreen> createState() => _TorrentScreenState();
}

class _TorrentScreenState extends State<TorrentScreen> {
  final TorrentManager _mgr = TorrentManager.instance;

  @override
  void initState() {
    super.initState();
    _mgr.addListener(_onChanged);
    _mgr.init();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _mgr.removeListener(_onChanged);
    super.dispose();
  }

  Color get _accent => widget.accentColor;

  Future<void> _pickFile() async {
    try {
      final String? path = await _mgr.pickTorrentFile();
      if (path == null || !mounted) return;
      await showAddTorrentFlow(context, source: path, savePath: widget.savePath, accent: _accent);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذّر فتح الملف: ${_cleanTorrentError(e)}', style: GoogleFonts.cairo())),
      );
    }
  }

  Future<void> _askMagnet() async {
    final TextEditingController ctrl = TextEditingController();
    final String? value = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) {
        return AlertDialog(
          backgroundColor: _kPanel,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text('إضافة تورنت من رابط', style: GoogleFonts.cairo(fontWeight: FontWeight.bold, fontSize: 16)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('الصق رابط Magnet أو رابط ملف .torrent أو رمز التجزئة (Info Hash)', style: GoogleFonts.cairo(fontSize: 12, color: Colors.grey[400], height: 1.5)),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                minLines: 2,
                maxLines: 4,
                textDirection: TextDirection.ltr,
                style: const TextStyle(fontSize: 12),
                decoration: InputDecoration(
                  hintText: 'magnet:?xt=urn:btih:...',
                  filled: true,
                  fillColor: Colors.white10,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                  suffixIcon: IconButton(
                    icon: Icon(Icons.content_paste_rounded, color: _accent),
                    onPressed: () async {
                      final ClipboardData? d = await Clipboard.getData(Clipboard.kTextPlain);
                      if (d != null && d.text != null) ctrl.text = d.text!.trim();
                    },
                  ),
                ),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text('إلغاء', style: GoogleFonts.cairo(color: Colors.grey))),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: _accent, foregroundColor: Colors.black),
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: Text('متابعة', style: GoogleFonts.cairo(fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );
    if (value == null || value.isEmpty || !mounted) return;
    final bool ok = value.startsWith('magnet:') ||
        value.startsWith('http://') ||
        value.startsWith('https://') ||
        RegExp(r'^[0-9a-fA-F]{40}$').hasMatch(value);
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('الرابط غير صالح. يجب أن يبدأ بـ magnet: أو يكون رابط ملف .torrent', style: GoogleFonts.cairo())),
      );
      return;
    }
    await showAddTorrentFlow(context, source: value, savePath: widget.savePath, accent: _accent);
  }

  void _showAddMenu() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: _kPanel,
      builder: (BuildContext ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const SizedBox(height: 14),
              ListTile(
                leading: Icon(Icons.link_rounded, color: _accent),
                title: Text('لصق رابط Magnet أو رابط تورنت', style: GoogleFonts.cairo(fontWeight: FontWeight.bold, fontSize: 14)),
                onTap: () {
                  Navigator.pop(ctx);
                  _askMagnet();
                },
              ),
              ListTile(
                leading: Icon(Icons.folder_open_rounded, color: _accent),
                title: Text('اختيار ملف .torrent من الجهاز', style: GoogleFonts.cairo(fontWeight: FontWeight.bold, fontSize: 14)),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickFile();
                },
              ),
              const SizedBox(height: 10),
            ],
          ),
        );
      },
    );
  }

  Future<void> _confirmDelete(TorrentItem t) async {
    bool alsoFiles = false;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) {
        return StatefulBuilder(
          builder: (BuildContext ctx2, StateSetter setD) {
            return AlertDialog(
              backgroundColor: _kPanel,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              title: Text('حذف التورنت', style: GoogleFonts.cairo(fontWeight: FontWeight.bold, fontSize: 16)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(t.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: GoogleFonts.cairo(fontSize: 13, color: Colors.grey[300])),
                  const SizedBox(height: 6),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    activeColor: _accent,
                    value: alsoFiles,
                    onChanged: (bool? v) => setD(() => alsoFiles = v ?? false),
                    title: Text('حذف الملفات المحمّلة من الجهاز أيضاً', style: GoogleFonts.cairo(fontSize: 12.5)),
                  ),
                ],
              ),
              actions: <Widget>[
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('إلغاء', style: GoogleFonts.cairo(color: Colors.grey))),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text('حذف', style: GoogleFonts.cairo(fontWeight: FontWeight.bold)),
                ),
              ],
            );
          },
        );
      },
    );
    if (ok == true) {
      await _mgr.remove(t.hash, deleteFiles: alsoFiles);
    }
  }

  void _showDetails(TorrentItem t) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _kPanel,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (BuildContext ctx) {
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.8,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Center(
                  child: Container(
                    margin: const EdgeInsets.only(top: 10, bottom: 8),
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                  child: Text(t.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: GoogleFonts.cairo(fontSize: 15, fontWeight: FontWeight.bold)),
                ),
                Expanded(
                  child: FutureBuilder<List<TorrentFileEntry>>(
                    future: _mgr.details(t.hash),
                    builder: (BuildContext c, AsyncSnapshot<List<TorrentFileEntry>> snap) {
                      if (snap.connectionState != ConnectionState.done) {
                        return Center(child: CircularProgressIndicator(color: _accent));
                      }
                      final List<TorrentFileEntry> files = snap.data ?? <TorrentFileEntry>[];
                      if (files.isEmpty) {
                        return Center(child: Text('لا توجد ملفات لعرضها', style: GoogleFonts.cairo(color: Colors.grey)));
                      }
                      return ListView.builder(
                        itemCount: files.length,
                        itemBuilder: (BuildContext c2, int i) {
                          final TorrentFileEntry f = files[i];
                          final String full = '${t.savePath}/${f.path}';
                          return ListTile(
                            dense: true,
                            enabled: f.selected,
                            leading: Icon(
                              f.isVideo ? Icons.play_circle_fill_rounded : Icons.insert_drive_file_outlined,
                              color: f.selected ? (f.isVideo ? _accent : Colors.white54) : Colors.white24,
                              size: 28,
                            ),
                            title: Text(f.name, maxLines: 2, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr, textAlign: TextAlign.left, style: GoogleFonts.cairo(fontSize: 12.5)),
                            subtitle: Text(
                              f.selected ? torrentFmtBytes(f.size) : '${torrentFmtBytes(f.size)}  •  غير محدد للتحميل',
                              style: GoogleFonts.cairo(fontSize: 11, color: Colors.grey[500]),
                            ),
                            onTap: () => _openFile(ctx, t, files, f, full),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _openFile(BuildContext sheetCtx, TorrentItem t, List<TorrentFileEntry> files, TorrentFileEntry f, String full) {
    if (!f.selected) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('هذا الملف لم يُحدَّد للتحميل', style: GoogleFonts.cairo())));
      return;
    }
    if (!File(full).existsSync()) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('الملف لم يبدأ تحميله بعد', style: GoogleFonts.cairo())));
      return;
    }
    if (f.isVideo) {
      final List<TorrentFileEntry> vids = files.where((TorrentFileEntry x) => x.selected && x.isVideo && File('${t.savePath}/${x.path}').existsSync()).toList();
      vids.sort((TorrentFileEntry a, TorrentFileEntry b) => proNaturalCompare(a.name, b.name));
      final int start = vids.indexWhere((TorrentFileEntry x) => x.index == f.index);
      final List<ProPlayerItem> items = vids.map((TorrentFileEntry x) => ProPlayerItem(title: x.name, path: '${t.savePath}/${x.path}')).toList();
      Navigator.pop(sheetCtx);
      Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => ProPlayerScreen(items: items, startIndex: start < 0 ? 0 : start, accentColor: _accent),
        ),
      );
    } else {
      OpenFilex.open(full);
    }
  }

  // ---------------------------------------------------------------
  // الواجهة
  // ---------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    final List<TorrentItem> items = _mgr.items;
    return Container(
      color: widget.bgColor,
      child: Column(
        children: <Widget>[
          _buildHeader(items),
          Expanded(
            child: items.isEmpty
                ? _buildEmpty()
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(14, 6, 14, 24),
                    itemCount: items.length,
                    itemBuilder: (BuildContext c, int i) => _buildCard(items[i]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(List<TorrentItem> items) {
    final int active = items.where((TorrentItem t) => t.isActive).length;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
      decoration: BoxDecoration(
        color: widget.cardColor,
        border: const Border(bottom: BorderSide(color: Colors.white10, width: 0.8)),
      ),
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.hub_rounded, color: _accent, size: 24),
              const SizedBox(width: 10),
              Text('التورنت', style: GoogleFonts.cairo(fontSize: 18, fontWeight: FontWeight.bold)),
              const Spacer(),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: _accent,
                  foregroundColor: Colors.black,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                ),
                onPressed: _showAddMenu,
                icon: const Icon(Icons.add_rounded, size: 20),
                label: Text('إضافة', style: GoogleFonts.cairo(fontWeight: FontWeight.bold, fontSize: 13)),
              ),
            ],
          ),
          if (items.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
              decoration: BoxDecoration(color: Colors.white.withOpacity(0.05), borderRadius: BorderRadius.circular(14)),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: <Widget>[
                  _headerStat(Icons.arrow_downward_rounded, torrentFmtSpeed(_mgr.totalDownRate), 'تحميل', Colors.greenAccent),
                  _headerStat(Icons.arrow_upward_rounded, torrentFmtSpeed(_mgr.totalUpRate), 'رفع', Colors.orangeAccent),
                  _headerStat(Icons.bolt_rounded, '$active', 'نشط', _accent),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _headerStat(IconData icon, String value, String label, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(icon, color: color, size: 18),
        const SizedBox(width: 6),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(value, style: GoogleFonts.cairo(fontSize: 12.5, fontWeight: FontWeight.bold)),
            Text(label, style: GoogleFonts.cairo(fontSize: 10, color: Colors.grey[500])),
          ],
        ),
      ],
    );
  }

  Widget _buildEmpty() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 92,
              height: 92,
              decoration: BoxDecoration(color: _accent.withOpacity(0.12), shape: BoxShape.circle),
              child: Icon(Icons.hub_rounded, color: _accent, size: 46),
            ),
            const SizedBox(height: 18),
            Text('لا توجد تورنتات بعد', style: GoogleFonts.cairo(fontSize: 17, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Text(
              'أضف رابط Magnet أو ملف .torrent واختر الملفات التي تريد تحميلها فقط',
              textAlign: TextAlign.center,
              style: GoogleFonts.cairo(fontSize: 12.5, color: Colors.grey[400], height: 1.6),
            ),
            const SizedBox(height: 22),
            SizedBox(
              width: 240,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: _accent,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                ),
                onPressed: _askMagnet,
                icon: const Icon(Icons.link_rounded),
                label: Text('لصق رابط Magnet', style: GoogleFonts.cairo(fontWeight: FontWeight.bold)),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: 240,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  side: BorderSide(color: _accent.withOpacity(0.6)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                ),
                onPressed: _pickFile,
                icon: Icon(Icons.folder_open_rounded, color: _accent),
                label: Text('اختيار ملف .torrent', style: GoogleFonts.cairo(fontWeight: FontWeight.bold, color: _accent)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCard(TorrentItem t) {
    final Color stateColor = t.completed ? Colors.greenAccent : (t.paused ? Colors.orangeAccent : _accent);
    final double progress = t.progress < 0 ? 0 : (t.progress > 1 ? 1 : t.progress);
    final IconData icon = t.completed ? Icons.check_circle_rounded : (t.paused ? Icons.pause_circle_rounded : Icons.downloading_rounded);
    final String filesLabel = t.selectedCount > 0 && t.selectedCount < t.fileCount ? '${t.selectedCount} من ${t.fileCount} ملف' : '${t.fileCount} ملف';

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: widget.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(color: stateColor.withOpacity(0.14), borderRadius: BorderRadius.circular(13)),
                child: Icon(icon, color: stateColor, size: 24),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(t.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: GoogleFonts.cairo(fontSize: 13.5, fontWeight: FontWeight.bold, height: 1.35)),
                    const SizedBox(height: 4),
                    Row(
                      children: <Widget>[
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(color: stateColor.withOpacity(0.14), borderRadius: BorderRadius.circular(8)),
                          child: Text(t.statusLabel, style: GoogleFonts.cairo(fontSize: 10.5, fontWeight: FontWeight.bold, color: stateColor)),
                        ),
                        const SizedBox(width: 8),
                        Text(filesLabel, style: GoogleFonts.cairo(fontSize: 10.5, color: Colors.grey[500])),
                      ],
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert_rounded, color: Colors.grey),
                color: _kPanel,
                onSelected: (String v) {
                  if (v == 'files') _showDetails(t);
                  if (v == 'toggle') (t.paused ? _mgr.resume(t.hash) : _mgr.pause(t.hash));
                  if (v == 'delete') _confirmDelete(t);
                },
                itemBuilder: (BuildContext c) => <PopupMenuEntry<String>>[
                  PopupMenuItem<String>(value: 'files', child: Text('الملفات', style: GoogleFonts.cairo(fontSize: 13))),
                  if (!t.completed)
                    PopupMenuItem<String>(value: 'toggle', child: Text(t.paused ? 'استئناف' : 'إيقاف مؤقت', style: GoogleFonts.cairo(fontSize: 13))),
                  PopupMenuItem<String>(value: 'delete', child: Text('حذف', style: GoogleFonts.cairo(fontSize: 13, color: Colors.redAccent))),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 7,
              backgroundColor: Colors.white10,
              valueColor: AlwaysStoppedAnimation<Color>(stateColor),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                '${(progress * 100).toStringAsFixed(1)}%  •  ${torrentFmtBytes(t.totalDone)} / ${torrentFmtBytes(t.totalWanted)}',
                style: GoogleFonts.cairo(fontSize: 11, color: Colors.grey[300]),
              ),
              if (t.isActive && t.downloadRate > 0)
                Text('↓ ${torrentFmtSpeed(t.downloadRate)}', style: GoogleFonts.cairo(fontSize: 11.5, fontWeight: FontWeight.bold, color: Colors.greenAccent)),
            ],
          ),
          if (t.isActive) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              'المصادر: ${t.seeds} • الأقران: ${t.peers}${t.etaSeconds > 0 ? '  •  المتبقي: ${torrentFmtEta(t.etaSeconds)}' : ''}',
              style: GoogleFonts.cairo(fontSize: 10.5, color: Colors.grey[500]),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              if (!t.completed)
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: Colors.white24),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: () => t.paused ? _mgr.resume(t.hash) : _mgr.pause(t.hash),
                    icon: Icon(t.paused ? Icons.play_arrow_rounded : Icons.pause_rounded, size: 18, color: Colors.white),
                    label: Text(t.paused ? 'استئناف' : 'إيقاف', style: GoogleFonts.cairo(fontSize: 12, color: Colors.white)),
                  ),
                ),
              if (!t.completed) const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: stateColor.withOpacity(0.18),
                    foregroundColor: stateColor,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () => _showDetails(t),
                  icon: Icon(t.completed ? Icons.play_circle_fill_rounded : Icons.folder_open_rounded, size: 18),
                  label: Text(t.completed ? 'الملفات / تشغيل' : 'الملفات', style: GoogleFonts.cairo(fontSize: 12, fontWeight: FontWeight.bold)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
