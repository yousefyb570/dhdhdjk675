import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:open_filex/open_filex.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart';
import 'pro_player.dart';
import 'torrent_manager.dart';
import 'torrent_screen.dart';
import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'dart:collection';
import 'dart:ui' as ui;

final FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin = FlutterLocalNotificationsPlugin();
const MethodChannel nativeChannel = MethodChannel('com.dropdownload/native');

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
  ));

  runApp(const DropDownloadApp());
  _initBackgroundServices();
}

Future<void> _initBackgroundServices() async {
  try {
    await MobileAds.instance.initialize();
  } catch (_) {}

  try {
    const AndroidInitializationSettings initAndroid = AndroidInitializationSettings('@mipmap/ic_launcher');
    const InitializationSettings initSettings = InitializationSettings(android: initAndroid);
    await flutterLocalNotificationsPlugin.initialize(initSettings);
  } catch (_) {}

  try {
    await [
      Permission.storage,
      Permission.notification,
    ].request();
  } catch (_) {}
}

class DropDownloadApp extends StatelessWidget {
  const DropDownloadApp({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Drop Download Pro',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        primaryColor: const Color(0xFF00E5FF),
        scaffoldBackgroundColor: const Color(0xFF04070E),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF00E5FF),
          secondary: Color(0xFF7C4DFF),
          surface: Color(0xFF0D1322),
        ),
        textTheme: GoogleFonts.cairoTextTheme(ThemeData.dark().textTheme),
        useMaterial3: true,
        snackBarTheme: SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF1B2438),
          contentTextStyle: GoogleFonts.cairo(color: Colors.white, fontSize: 13),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
        bottomSheetTheme: const BottomSheetThemeData(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        ),
        pageTransitionsTheme: const PageTransitionsTheme(builders: {
          TargetPlatform.android: FadeUpwardsPageTransitionsBuilder(),
        }),
      ),
      builder: (context, child) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: child!,
        );
      },
      home: const MainScreen(),
    );
  }
}

class ServerFileInfo {
  final String realFileName;
  final int contentLength;
  final bool supportsRanges;
  final bool isHlsStream;
  final String mimeType;
  final String finalUrl;

  ServerFileInfo({
    required this.realFileName,
    required this.contentLength,
    required this.supportsRanges,
    required this.isHlsStream,
    required this.mimeType,
    required this.finalUrl,
  });
}

class DetectedMedia {
  final String url;
  final String referer;
  String title;
  String type;
  String quality;
  String sizeText;
  bool isHls;
  bool isSubtitle;
  bool isSelectedForBatch;

  DetectedMedia({
    required this.url,
    required this.referer,
    required this.title,
    required this.type,
    this.quality = 'تلقائي',
    this.sizeText = 'جاري الفحص...',
    this.isHls = false,
    this.isSubtitle = false,
    this.isSelectedForBatch = false,
  });
}

class BrowserTabModel {
  final String id;
  String title;
  String url;
  bool isHome;
  bool isIncognito;
  final GlobalKey webViewKey = GlobalKey();
  InAppWebViewController? controller;

  BrowserTabModel({
    required this.id,
    this.title = 'الرئيسية',
    this.url = 'about:blank',
    this.isHome = true,
    this.isIncognito = false,
  });
}

class DownloadTaskModel {
  final int notifId;
  final String id;
  String fileName;
  String url;
  final String referer;
  final String cookies;
  final String savePath;
  final String category;
  final String sourceDomain;
  final bool isHls;
  bool isPrivate;
  int totalBytes;
  int downloadedBytes;
  int totalSegments;
  int completedSegments;
  int lastPlaybackPositionMs;
  double speedBytesPerSec;
  String status;
  String errorMessage;
  bool isPaused;
  bool isCancelled;
  List<HttpClient> activeClients = [];
  List<int> chunkProgress;

  DownloadTaskModel({
    required this.notifId,
    required this.id,
    required this.fileName,
    required this.url,
    required this.referer,
    required this.cookies,
    required this.savePath,
    required this.category,
    this.sourceDomain = 'Web',
    this.isHls = false,
    this.isPrivate = false,
    this.totalBytes = 0,
    this.downloadedBytes = 0,
    this.totalSegments = 0,
    this.completedSegments = 0,
    this.lastPlaybackPositionMs = 0,
    this.speedBytesPerSec = 0,
    this.status = 'downloading',
    this.errorMessage = '',
    this.isPaused = false,
    this.isCancelled = false,
    required this.chunkProgress,
  });

  double get progress {
    if (isHls && totalSegments > 0) {
      return (completedSegments / totalSegments).clamp(0.0, 1.0);
    }
    return totalBytes > 0 ? (downloadedBytes / totalBytes).clamp(0.0, 1.0) : 0.0;
  }

  String get etaText {
    if (speedBytesPerSec <= 0 || totalBytes <= 0 || downloadedBytes >= totalBytes) return '';
    int remainingSec = ((totalBytes - downloadedBytes) / speedBytesPerSec).round();
    if (remainingSec < 60) return '${remainingSec}ث متبقية';
    if (remainingSec < 3600) return '${(remainingSec / 60).floor()}د ${remainingSec % 60}ث';
    return '${(remainingSec / 3600).floor()}س ${((remainingSec % 3600) / 60).floor()}د';
  }

  String get seriesGroup {
    String clean = fileName.replaceAll(RegExp(r'\.[^.]+$'), '');
    clean = clean.replaceAll(RegExp(r'(حلقة|الحلقة|ep|episode|part|جزء|\d+)', caseSensitive: false), '').trim();
    return clean.length > 3 ? clean : 'ملفات عامة';
  }

  Map<String, dynamic> toJson() => {
        'notifId': notifId,
        'id': id,
        'fileName': fileName,
        'url': url,
        'referer': referer,
        'cookies': cookies,
        'savePath': savePath,
        'category': category,
        'sourceDomain': sourceDomain,
        'isHls': isHls,
        'isPrivate': isPrivate,
        'totalBytes': totalBytes,
        'downloadedBytes': downloadedBytes,
        'totalSegments': totalSegments,
        'completedSegments': completedSegments,
        'lastPlaybackPositionMs': lastPlaybackPositionMs,
        'status': (status == 'downloading' || status == 'queued') ? 'paused' : status,
      };

  factory DownloadTaskModel.fromJson(Map<String, dynamic> json) => DownloadTaskModel(
        notifId: json['notifId'] ?? 0,
        id: json['id'] ?? '',
        fileName: json['fileName'] ?? 'video.mp4',
        url: json['url'] ?? '',
        referer: json['referer'] ?? '',
        cookies: json['cookies'] ?? '',
        savePath: json['savePath'] ?? '',
        category: json['category'] ?? 'video',
        sourceDomain: json['sourceDomain'] ?? 'Web',
        isHls: json['isHls'] ?? false,
        isPrivate: json['isPrivate'] ?? false,
        totalBytes: json['totalBytes'] ?? 0,
        downloadedBytes: json['downloadedBytes'] ?? 0,
        totalSegments: json['totalSegments'] ?? 0,
        completedSegments: json['completedSegments'] ?? 0,
        lastPlaybackPositionMs: json['lastPlaybackPositionMs'] ?? 0,
        status: json['status'] ?? 'paused',
        isPaused: (json['status'] ?? 'paused') != 'completed',
        chunkProgress: List.filled(8, 0),
      );
}

class MainScreen extends StatefulWidget {
  const MainScreen({Key? key}) : super(key: key);

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> with WidgetsBindingObserver {
  // === إعلانات الفيديو بمكافأة عند بدء التحميل فقط (AdMob Rewarded) ===
  RewardedAd? _rewardedVideoAd;
  bool _isVideoAdReady = false;
  DateTime? _lastAdShownTime;
  final bool _useTestAdsForNow = true;
  final String _realVideoAdUnitId = 'ca-app-pub-4905632025712548/6971673732';
  final String _testVideoAdUnitId = 'ca-app-pub-3940256099942544/5224354917';
  String get _activeVideoAdUnitId => _useTestAdsForNow ? _testVideoAdUnitId : _realVideoAdUnitId;

  // === تخصيص المظهر والألوان (Dynamic Theme Accent) ===
  int _accentColorIndex = 0;
  final List<Color> _accentColors = [
    const Color(0xFF00E5FF),
    const Color(0xFF9D4EDD),
    const Color(0xFF00E676),
    const Color(0xFFFFB300),
    const Color(0xFFFF1744),
  ];
  Color get _accentColor => _accentColors[_accentColorIndex % _accentColors.length];

  int _selectedIndex = 0;
  String _selectedCategory = 'all';
  String _searchQuery = '';
  bool _groupBySeries = false;
  bool _compactView = false;

  final List<BrowserTabModel> _tabs = [BrowserTabModel(id: 'tab_1')];
  int _activeTabIndex = 0;
  bool _isDesktopMode = false;
  bool _forceWebDarkMode = false;
  bool _blockImagesMode = false;
  bool _showFindInPage = false;

  List<Map<String, String>> _bookmarks = [
    {'title': 'Google', 'url': 'https://www.google.com'},
    {'title': 'Archive', 'url': 'https://archive.org'},
    {'title': '1Fichier', 'url': 'https://1fichier.com'},
    {'title': 'OpenSubtitles', 'url': 'https://www.opensubtitles.org'},
  ];

  bool _vaultUnlocked = false;
  String _vaultPin = '0000';

  HttpServer? _localWifiServer;
  String? _localServerAddress;

  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _searchDownloadsCtrl = TextEditingController();
  final TextEditingController _findInPageCtrl = TextEditingController();
  final FocusNode _urlFocusNode = FocusNode();

  double webProgress = 0;
  final bool _adBlockEnabled = true;
  bool _amoledDark = true;
  final bool _smartAutoRename = true;
  final bool _queueModeEnabled = true;
  bool _wifiOnlyMode = false;
  bool _smartFolderRouting = false;
  bool _vibrateOnComplete = true;
  bool _autoRemoveCompleted = false;
  int _speedLimitKBps = 0;

  int _blockedAdsCount = 0;
  DateTime _lastPopupNotice = DateTime.fromMillisecondsSinceEpoch(0);
  int _totalDownloadedMonthBytes = 0;
  TimeOfDay? _scheduledStartTime;
  TimeOfDay? _scheduledStopTime;
  Timer? _schedulerTimer;
  StreamSubscription? _connectivitySub;
  String _lastCheckedClipboard = '';

  final List<DetectedMedia> detectedMediaList = [];
  List<DownloadTaskModel> downloadsList = [];
  Timer? _domScannerTimer;
  Timer? _backgroundKeepAliveTimer;

  int _threadsCount = 16;
  String _customSavePath = '/storage/emulated/0/Download/DropDownload';
  final bool _clipboardMonitorEnabled = true;

  final String _mobileUserAgent =
      'Mozilla/5.0 (Linux; Android 13; SM-S918B) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Mobile Safari/537.36';
  final String _desktopUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36';

  String get _currentUserAgent => _isDesktopMode ? _desktopUserAgent : _mobileUserAgent;
  BrowserTabModel get _activeTab => _tabs[_activeTabIndex];

  final List<String> _adDomains = [
    'doubleclick.net',
    'googlesyndication.com',
    'googleadservices.com',
    'googletagservices.com',
    'adnxs.com',
    'popads.net',
    'popcash.net',
    'propellerads.com',
    'exoclick.com',
    'juicyads.com',
    'adsterra.com',
    'hilltopads.net',
    'taboola.com',
    'outbrain.com',
    'mgid.com',
    'revcontent.com',
    'criteo.com',
    'rubiconproject.com',
    'pubmatic.com',
    'openx.net',
    'smartadserver.com',
    'adform.net',
    'clickadu.com',
    'monetag.com',
    'onclickalgo.com',
    'acscdn.com',
    'histats.com',
    'yandex.ru/ads',
    'adroll.com',
    'bidswitch.net',
    'casalemedia.com',
    'contextweb.com',
    'indexexchange.com',
    'lijit.com',
    'mathtag.com',
    'media.net',
    'moatads.com',
    'quantserve.com',
    'scorecardresearch.com',
    'sharethrough.com',
    'spotxchange.com',
    'teads.tv',
    'triplelift.com',
    'zedo.com',
    'adcolony.com',
    'applovin.com',
    'inmobi.com',
    'vungle.com',
    'unityads.unity3d.com',
    'adcash.com',
    'bidvertiser.com',
    'infolinks.com',
    'yllix.com',
    'trafficjunky.net',
    'a-ads.com',
    'ad-maven.com',
    'admaven.com',
    'adskeeper.com',
    'adspyglass.com',
    'clickadilla.com',
    'evadav.com',
    'zeropark.com',
    'exosrv.com',
    'exdynsrv.com',
    'magsrv.com',
    'highperformanceformat.com',
    'effectivegatecpm.com',
    'profitablecpmrate.com',
    'highcpmrevenuegate.com',
    'cpmrevenuegate.com',
  ];

  bool _isAdUrl(String url) {
    String lower = url.toLowerCase();
    for (String domain in _adDomains) {
      if (lower.contains(domain)) return true;
    }
    return false;
  }

  // هل الرابطان لنفس الموقع (نفس اسم المضيف بعد حذف www)؟
  bool _isSameHost(String a, String b) {
    try {
      String ha = Uri.parse(a).host.toLowerCase();
      String hb = Uri.parse(b).host.toLowerCase();
      if (ha.startsWith('www.')) ha = ha.substring(4);
      if (hb.startsWith('www.')) hb = hb.substring(4);
      return ha.isNotEmpty && ha == hb;
    } catch (_) {
      return false;
    }
  }

  // إشعار قصير عند منع رابط يفتح موقعاً آخر، مع زر لفتحه يدوياً إذا كان رابطاً شرعياً
  void _notifyPopupBlocked(InAppWebViewController controller, String url) {
    if (!mounted) return;
    final DateTime now = DateTime.now();
    if (now.difference(_lastPopupNotice).inSeconds < 4) return;
    _lastPopupNotice = now;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('تم منع نافذة منبثقة', style: GoogleFonts.cairo()),
        duration: const Duration(seconds: 4),
        action: SnackBarAction(
          label: 'فتح',
          onPressed: () {
            controller.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
          },
        ),
      ),
    );
  }

  final String _deepSnifferAndZeroAdScript = """
    (function() {
      if (window.__dropSnifferInjected) return;
      window.__dropSnifferInjected = true;

      var __fakeWin = {
        closed: false, focus: function() {}, blur: function() {}, close: function() {},
        postMessage: function() {},
        location: { href: '', assign: function() {}, replace: function() {} },
        document: { write: function() {}, writeln: function() {}, open: function() {}, close: function() {} }
      };
      var __blockedOpen = function() { return __fakeWin; };
      try {
        Object.defineProperty(window, 'open', { value: __blockedOpen, writable: false, configurable: false });
      } catch (e) { try { window.open = __blockedOpen; } catch (e2) {} }

      try {
        var __origAnchorClick = HTMLAnchorElement.prototype.click;
        HTMLAnchorElement.prototype.click = function() {
          try {
            var t = (this.target || '').toLowerCase();
            var h = this.href || '';
            if (!this.isConnected && t === '_blank' && h.indexOf('http') === 0 && this.hostname !== window.location.hostname) {
              return;
            }
          } catch (e) {}
          return __origAnchorClick.apply(this, arguments);
        };
      } catch (e) {}

      function removeClickOverlays() {
        try {
          if (window !== window.top || !document.body) return;
          var vw = window.innerWidth, vh = window.innerHeight;
          var kids = document.body.children;
          for (var i = kids.length - 1; i >= 0; i--) {
            var el = kids[i];
            if (!el || el.tagName === 'SCRIPT' || el.tagName === 'STYLE') continue;
            var cs = window.getComputedStyle(el);
            if (cs.position !== 'fixed' && cs.position !== 'absolute') continue;
            var z = parseInt(cs.zIndex, 10) || 0;
            if (z < 100) continue;
            var r = el.getBoundingClientRect();
            if (r.width < vw * 0.85 || r.height < vh * 0.85) continue;
            var bg = cs.backgroundColor || '';
            var transparent = (bg === 'transparent' || bg === 'rgba(0, 0, 0, 0)' || parseFloat(cs.opacity) < 0.05);
            var noText = ((el.innerText || '').trim().length === 0);
            var interactive = el.querySelector('video, canvas, input, textarea, select, form, button, svg');
            if (transparent && noText && !interactive) {
              el.remove();
            }
          }
        } catch (e) {}
      }
      setInterval(removeClickOverlays, 800);

      function purgeAllAds() {
        try {
          var selectors = [
            'ins.adsbygoogle', '[id*="google_ads"]', '[id*="ad-container"]', '[id*="ad_container"]',
            '[class*="ad-banner"]', '[class*="ad_banner"]', '[class*="adsbox"]', '[class*="popup"]',
            '[class*="popunder"]', '[class*="overlay-ad"]', '[data-ad-slot]', '[data-ad-client]',
            'iframe[src*="ads"]', 'iframe[src*="doubleclick"]', 'iframe[src*="adsterra"]',
            'iframe[src*="propeller"]', 'iframe[src*="popads"]', 'iframe[src*="mgid"]',
            'iframe[src*="taboola"]', 'iframe[src*="outbrain"]', 'a[href*="doubleclick"]',
            'a[href*="adsterra"]', 'a[href*="propellerads"]'
          ];
          selectors.forEach(function(sel) {
            document.querySelectorAll(sel).forEach(function(el) {
              el.style.setProperty('display', 'none', 'important');
              el.remove();
            });
          });
        } catch(e) {}
      }

      purgeAllAds();
      var observer = new MutationObserver(function() { purgeAllAds(); });
      if (document.documentElement) {
        observer.observe(document.documentElement, { childList: true, subtree: true });
      }
      setInterval(purgeAllAds, 1200);

      function notifyFlutter(url, tag, extra) {
        if (!url || typeof url !== 'string') return;
        try {
          var fullUrl = new URL(url, window.location.href).href;
          if (fullUrl.startsWith('http') && window.flutter_inappwebview && window.flutter_inappwebview.callHandler) {
            window.flutter_inappwebview.callHandler('onMediaDetected', fullUrl, tag, window.location.href, document.title || '', extra || '');
          }
        } catch(e) {}
      }

      function isTargetMedia(url) {
        if (!url) return false;
        var u = url.toLowerCase();
        return u.includes('.m3u8') || u.includes('.mp4') || u.includes('.mpd') || 
               u.includes('.mkv') || u.includes('.webm') || u.includes('.mp3') || 
               u.includes('.m4a') || u.includes('.vtt') || u.includes('.srt') ||
               u.includes('mime=video') || u.includes('/manifest');
      }

      var origFetch = window.fetch;
      window.fetch = function() {
        var url = arguments[0];
        if (typeof url === 'object' && url.url) url = url.url;
        if (isTargetMedia(url)) notifyFlutter(url, 'Fetch Stream', '');
        return origFetch.apply(this, arguments).then(function(response) {
          try {
            var cType = response.headers.get('content-type') || '';
            if (cType.includes('mpegurl') || cType.includes('video/') || cType.includes('vtt') || cType.includes('subrip')) {
              notifyFlutter(response.url || url, 'Media Response', '');
            }
          } catch(e) {}
          return response;
        });
      };

      var origOpen = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function(method, url) {
        this._dropUrl = url;
        if (isTargetMedia(url)) notifyFlutter(url, 'XHR Stream', '');
        return origOpen.apply(this, arguments);
      };

      var origSend = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.send = function() {
        this.addEventListener('readystatechange', function() {
          if (this.readyState === 4) {
            try {
              var cType = this.getResponseHeader('content-type') || '';
              if (cType.includes('mpegurl') || cType.includes('video/') || cType.includes('vtt') || isTargetMedia(this.responseURL)) {
                notifyFlutter(this.responseURL || this._dropUrl, 'XHR Media', '');
              }
            } catch(e) {}
          }
        });
        return origSend.apply(this, arguments);
      };

      function scanPageElements() {
        document.querySelectorAll('video, source').forEach(function(el) {
          if (el.src && el.src.startsWith('http')) notifyFlutter(el.src, 'HTML5 Player', '');
          if (el.currentSrc && el.currentSrc.startsWith('http')) notifyFlutter(el.currentSrc, 'HTML5 Player', '');
        });
        document.querySelectorAll('track').forEach(function(tr) {
          if (tr.src && tr.src.startsWith('http')) {
            notifyFlutter(tr.src, 'Subtitle Track', tr.label || tr.srclang || 'ترجمة');
          }
        });
      }
      setInterval(scanPageElements, 2000);
    })();
  """;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future.delayed(const Duration(seconds: 1), _loadRewardedVideoAd);
    _initDefaultDir();
    _loadSettingsAndDownloads();
    _setupShareReceiver();
    _setupWifiGuard();
    _setupScheduler();
    TorrentManager.instance.onActivityChanged = _syncForegroundKeepAliveService;
    TorrentManager.instance.init();

    _domScannerTimer = Timer.periodic(const Duration(seconds: 3), (_) => _scanPageForVideos());
    _backgroundKeepAliveTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      for (var task in downloadsList) {
        if (task.status == 'downloading' && !task.isPaused && !task.isCancelled) {
          _updateNotification(task);
        }
      }
    });
  }

  void _setupShareReceiver() async {
    nativeChannel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedText') {
        String text = (call.arguments ?? '').toString().trim();
        _handleIncomingSharedText(text);
      }
      if (call.method == 'onTorrentIntent') {
        _openTorrentSource((call.arguments ?? '').toString());
      }
    });
    try {
      String? initialText = await nativeChannel.invokeMethod('getInitialSharedText');
      if (initialText != null && initialText.isNotEmpty) {
        _handleIncomingSharedText(initialText);
      }
    } catch (_) {}
    try {
      final String? initialTorrent = await nativeChannel.invokeMethod('getInitialTorrent');
      if (initialTorrent != null && initialTorrent.isNotEmpty) {
        final String torrentSrc = initialTorrent;
        Future.delayed(const Duration(milliseconds: 900), () => _openTorrentSource(torrentSrc));
      }
    } catch (_) {}
  }

  // فتح مصدر تورنت (رابط magnet أو مسار ملف .torrent) داخل تبويب التورنت
  void _openTorrentSource(String source) {
    if (!mounted || source.trim().isEmpty) return;
    setState(() => _selectedIndex = 3);
    showAddTorrentFlow(context, source: source, savePath: '$_customSavePath/Torrents', accent: _accentColor);
  }

  Future<void> _openTorrentFromUrl(String url, String referer) async {
    final String? path = await TorrentManager.instance.downloadTorrentFile(url, referer: referer, userAgent: _currentUserAgent);
    if (!mounted) return;
    if (path == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذّر تحميل ملف التورنت', style: GoogleFonts.cairo())),
      );
      return;
    }
    _openTorrentSource(path);
  }

  void _handleIncomingSharedText(String text) {
    final RegExpMatch? magnetMatch = RegExp(r'magnet:\?[^\s]+').firstMatch(text);
    if (magnetMatch != null && magnetMatch.group(0) != null) {
      final String magnetLink = magnetMatch.group(0)!;
      Future.delayed(const Duration(milliseconds: 500), () => _openTorrentSource(magnetLink));
      return;
    }
    RegExp urlReg = RegExp(r'(https?://[^\s]+)');
    var match = urlReg.firstMatch(text);
    if (match != null && match.group(0) != null) {
      String extractedUrl = match.group(0)!;
      Future.delayed(const Duration(milliseconds: 500), () {
        if (mounted) _showPreDownloadDialog(extractedUrl);
      });
    }
  }

  void _setupWifiGuard() {
    _connectivitySub = Connectivity().onConnectivityChanged.listen((List<ConnectivityResult> results) {
      if (!_wifiOnlyMode) return;
      bool hasWifi = results.contains(ConnectivityResult.wifi);
      if (!hasWifi) {
        for (var task in downloadsList.where((d) => d.status == 'downloading')) {
          _pauseDownload(task);
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('تم إيقاف التحميل مؤقتاً لحماية الباقة (انقطع Wi-Fi)', style: GoogleFonts.cairo())),
          );
        }
      } else {
        for (var task in downloadsList.where((d) => d.status == 'paused')) {
          _enqueueOrStartDownload(
            url: task.url,
            referer: task.referer,
            cookies: task.cookies,
            fileName: task.fileName,
            knownSize: task.totalBytes,
            supportsRanges: true,
            isHls: task.isHls,
            existingTask: task,
          );
        }
      }
    });
  }

  void _setupScheduler() {
    _schedulerTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      final now = TimeOfDay.now();

      if (_scheduledStartTime != null &&
          now.hour == _scheduledStartTime!.hour &&
          now.minute == _scheduledStartTime!.minute) {
        _scheduledStartTime = null;
        for (var task in downloadsList.where((d) => d.status == 'paused' || d.status == 'queued')) {
          _enqueueOrStartDownload(
            url: task.url,
            referer: task.referer,
            cookies: task.cookies,
            fileName: task.fileName,
            knownSize: task.totalBytes,
            supportsRanges: true,
            isHls: task.isHls,
            existingTask: task,
          );
        }
        if (mounted) setState(() {});
      }

      if (_scheduledStopTime != null &&
          now.hour == _scheduledStopTime!.hour &&
          now.minute == _scheduledStopTime!.minute) {
        _scheduledStopTime = null;
        for (var task in downloadsList.where((d) => d.status == 'downloading')) {
          _pauseDownload(task);
        }
        if (mounted) setState(() {});
      }
    });
  }

  Future<void> _syncForegroundKeepAliveService() async {
    bool anyActive = downloadsList.any((d) => d.status == 'downloading') || TorrentManager.instance.hasActive;
    try {
      if (anyActive) {
        await nativeChannel.invokeMethod('startKeepAlive');
      } else {
        await nativeChannel.invokeMethod('stopKeepAlive');
      }
    } catch (_) {}
  }

  void _loadRewardedVideoAd() {
    RewardedAd.load(
      adUnitId: _activeVideoAdUnitId,
      request: const AdRequest(),
      rewardedAdLoadCallback: RewardedAdLoadCallback(
        onAdLoaded: (RewardedAd ad) {
          _rewardedVideoAd = ad;
          _isVideoAdReady = true;
        },
        onAdFailedToLoad: (LoadAdError error) {
          _isVideoAdReady = false;
          _rewardedVideoAd = null;
          Future.delayed(const Duration(seconds: 15), () {
            if (mounted && !_isVideoAdReady) _loadRewardedVideoAd();
          });
        },
      ),
    );
  }

  void _showVideoAdThenDownload(VoidCallback onStartDownload) {
    bool canShowByTime = _lastAdShownTime == null ||
        DateTime.now().difference(_lastAdShownTime!).inMinutes >= 2;

    if (_isVideoAdReady && _rewardedVideoAd != null && canShowByTime) {
      bool downloadStarted = false;
      _rewardedVideoAd!.fullScreenContentCallback = FullScreenContentCallback(
        onAdDismissedFullScreenContent: (RewardedAd ad) {
          ad.dispose();
          _isVideoAdReady = false;
          _lastAdShownTime = DateTime.now();
          _loadRewardedVideoAd();
          if (!downloadStarted) {
            downloadStarted = true;
            onStartDownload();
          }
        },
        onAdFailedToShowFullScreenContent: (RewardedAd ad, AdError error) {
          ad.dispose();
          _isVideoAdReady = false;
          _loadRewardedVideoAd();
          if (!downloadStarted) {
            downloadStarted = true;
            onStartDownload();
          }
        },
      );

      _rewardedVideoAd!.show(
        onUserEarnedReward: (AdWithoutView ad, RewardItem reward) {
          if (!downloadStarted) {
            downloadStarted = true;
            onStartDownload();
          }
        },
      );
    } else {
      if (!_isVideoAdReady) _loadRewardedVideoAd();
      onStartDownload();
    }
  }

  Future<void> _saveDownloadsToDisk() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      List<String> encoded = downloadsList.map((t) => jsonEncode(t.toJson())).toList();
      await prefs.setStringList('saved_downloads_v6', encoded);
      await prefs.setString('vault_pin', _vaultPin);
      await prefs.setInt('total_downloaded_bytes', _totalDownloadedMonthBytes);
      await prefs.setInt('blocked_ads_count', _blockedAdsCount);
      await prefs.setInt('accent_color_idx', _accentColorIndex);
      await prefs.setString('saved_bookmarks_v6', jsonEncode(_bookmarks));
    } catch (_) {}
  }

  Future<void> _loadSettingsAndDownloads() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _vaultPin = prefs.getString('vault_pin') ?? '0000';
      _totalDownloadedMonthBytes = prefs.getInt('total_downloaded_bytes') ?? 0;
      _blockedAdsCount = prefs.getInt('blocked_ads_count') ?? 0;
      _accentColorIndex = prefs.getInt('accent_color_idx') ?? 0;

      String? bmRaw = prefs.getString('saved_bookmarks_v6');
      if (bmRaw != null) {
        List<dynamic> decodedBm = jsonDecode(bmRaw);
        _bookmarks = decodedBm.map((e) => Map<String, String>.from(e)).toList();
      }

      List<String>? saved = prefs.getStringList('saved_downloads_v6');
      if (saved != null && saved.isNotEmpty) {
        List<DownloadTaskModel> loaded = saved.map((s) => DownloadTaskModel.fromJson(jsonDecode(s))).toList();
        if (mounted) {
          setState(() {
            downloadsList = loaded;
          });
        }
      } else if (mounted) {
        setState(() {});
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _rewardedVideoAd?.dispose();
    _connectivitySub?.cancel();
    _schedulerTimer?.cancel();
    _saveDownloadsToDisk();
    _stopLocalWifiServer();
    WidgetsBinding.instance.removeObserver(this);
    _domScannerTimer?.cancel();
    _backgroundKeepAliveTimer?.cancel();
    _urlController.dispose();
    _searchDownloadsCtrl.dispose();
    _findInPageCtrl.dispose();
    _urlFocusNode.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _saveDownloadsToDisk();
      _syncForegroundKeepAliveService();
    } else if (state == AppLifecycleState.resumed) {
      if (_clipboardMonitorEnabled) {
        _checkClipboardForLinks();
      }
    }
  }

  Future<void> _scanMediaFileInGallery(String filePath) async {
    if (!Platform.isAndroid) return;
    try {
      await Process.run('am', [
        'broadcast',
        '-a',
        'android.intent.action.MEDIA_SCANNER_SCAN_FILE',
        '-d',
        'file://$filePath',
      ]);
    } catch (_) {}
  }

  Future<void> _checkClipboardForLinks() async {
    try {
      ClipboardData? data = await Clipboard.getData(Clipboard.kTextPlain);
      String text = (data?.text ?? '').trim();
      if (text.isNotEmpty &&
          text != _lastCheckedClipboard &&
          (text.startsWith('http://') || text.startsWith('https://'))) {
        _lastCheckedClipboard = text;
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF0D1322),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: _accentColor)),
            duration: const Duration(seconds: 6),
            content: Row(
              children: [
                Icon(Icons.link_rounded, color: _accentColor),
                const SizedBox(width: 8),
                Expanded(child: Text('تم اكتشاف رابط منسوخ، هل تريد تحميله؟', style: GoogleFonts.cairo(fontSize: 12, color: Colors.white))),
              ],
            ),
            action: SnackBarAction(
              label: 'تحميل',
              textColor: _accentColor,
              onPressed: () => _showPreDownloadDialog(text),
            ),
          ),
        );
      }
    } catch (_) {}
  }

  Future<void> _initDefaultDir() async {
    if (Platform.isAndroid) {
      Directory dir = Directory('/storage/emulated/0/Download/DropDownload');
      if (!await dir.exists()) {
        try {
          await dir.create(recursive: true);
        } catch (_) {
          dir = Directory('/storage/emulated/0/Download');
        }
      }
      if (mounted) setState(() => _customSavePath = dir.path);
    } else {
      final dir = await getApplicationDocumentsDirectory();
      if (mounted) setState(() => _customSavePath = dir.path);
    }
  }

  Future<String> _resolveTargetDirectory(String category) async {
    if (!_smartFolderRouting || !Platform.isAndroid) return _customSavePath;
    String base = '/storage/emulated/0/Download/DropDownload';
    if (category == 'video') base = '/storage/emulated/0/Movies/DropDownload';
    if (category == 'audio') base = '/storage/emulated/0/Music/DropDownload';
    if (category == 'doc') base = '/storage/emulated/0/Documents/DropDownload';
    Directory dir = Directory(base);
    if (!await dir.exists()) {
      try {
        await dir.create(recursive: true);
      } catch (_) {
        return _customSavePath;
      }
    }
    return dir.path;
  }

  String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const suffixes = ['B', 'KB', 'MB', 'GB'];
    int i = 0;
    double size = bytes.toDouble();
    while (size >= 1024 && i < suffixes.length - 1) {
      size /= 1024;
      i++;
    }
    return '${size.toStringAsFixed(2)} ${suffixes[i]}';
  }

  String _detectCategory(String fileName) {
    String lower = fileName.toLowerCase();
    if (lower.endsWith('.vtt') ||
        lower.endsWith('.srt') ||
        lower.endsWith('.ass') ||
        lower.endsWith('.pdf') ||
        lower.endsWith('.doc') ||
        lower.endsWith('.docx') ||
        lower.endsWith('.txt')) {
      return 'doc';
    } else if (lower.endsWith('.mp4') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.webm') ||
        lower.endsWith('.ts') ||
        lower.endsWith('.mov')) {
      return 'video';
    } else if (lower.endsWith('.mp3') ||
        lower.endsWith('.m4a') ||
        lower.endsWith('.wav') ||
        lower.endsWith('.aac') ||
        lower.endsWith('.ogg')) {
      return 'audio';
    } else if (lower.endsWith('.apk') || lower.endsWith('.zip') || lower.endsWith('.rar')) {
      return 'app';
    }
    return 'doc';
  }

  IconData _getMediaIcon(String fileName, {bool isSubtitle = false}) {
    String lower = fileName.toLowerCase();
    if (isSubtitle || lower.endsWith('.vtt') || lower.endsWith('.srt') || lower.endsWith('.ass')) {
      return Icons.subtitles_rounded;
    } else if (lower.endsWith('.mp3') ||
        lower.endsWith('.m4a') ||
        lower.endsWith('.wav') ||
        lower.endsWith('.aac') ||
        lower.endsWith('.ogg')) {
      return Icons.audiotrack_rounded;
    } else if (lower.endsWith('.apk') || lower.endsWith('.zip') || lower.endsWith('.rar')) {
      return Icons.android_rounded;
    } else if (lower.endsWith('.pdf') || lower.endsWith('.doc') || lower.endsWith('.docx') || lower.endsWith('.txt')) {
      return Icons.description_rounded;
    }
    return Icons.movie_creation_rounded;
  }

  Color _getMediaColor(String fileName, {bool isSubtitle = false}) {
    String lower = fileName.toLowerCase();
    if (isSubtitle || lower.endsWith('.vtt') || lower.endsWith('.srt') || lower.endsWith('.ass')) {
      return Colors.amberAccent;
    } else if (lower.endsWith('.mp3') ||
        lower.endsWith('.m4a') ||
        lower.endsWith('.wav') ||
        lower.endsWith('.aac') ||
        lower.endsWith('.ogg')) {
      return Colors.purpleAccent;
    } else if (lower.endsWith('.apk') || lower.endsWith('.zip') || lower.endsWith('.rar')) {
      return Colors.orangeAccent;
    } else if (lower.endsWith('.pdf') || lower.endsWith('.doc') || lower.endsWith('.docx') || lower.endsWith('.txt')) {
      return Colors.tealAccent;
    }
    return _accentColor;
  }

  String _getSmartTitleName(String fallbackName, String pageTitle, String ext) {
    if (!_smartAutoRename || pageTitle.trim().isEmpty) return fallbackName;
    String cleanTitle = pageTitle
        .replaceAll(RegExp(r'[<>:"/\\|?*\n\r]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleanTitle.length > 45) cleanTitle = cleanTitle.substring(0, 45).trim();
    if (cleanTitle.length < 3 || cleanTitle.toLowerCase().contains('google')) return fallbackName;
    return '$cleanTitle$ext';
  }

  Future<void> _updateNotification(DownloadTaskModel task) async {
    try {
      int progressPercent = (task.progress * 100).toInt();
      bool isOngoing = task.status == 'downloading';
      String body = task.status == 'completed'
          ? 'اكتمل التحميل (${formatBytes(task.downloadedBytes)})'
          : task.status == 'queued'
              ? 'في طابور الانتظار...'
              : task.status == 'paused'
                  ? 'متوقف مؤقتاً ($progressPercent%)'
                  : task.status == 'error'
                      ? 'جاري إعادة الاتصال... ($progressPercent%)'
                      : '$progressPercent% • ${formatBytes(task.speedBytesPerSec.toInt())}/ث • ${task.etaText}';

      AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
        'drop_download_active_bg',
        'التحميلات في الخلفية',
        channelDescription: 'إبقاء التحميل نشطاً أثناء الخروج من التطبيق',
        importance: Importance.low,
        priority: Priority.low,
        ongoing: isOngoing,
        autoCancel: !isOngoing,
        onlyAlertOnce: true,
        showProgress: isOngoing,
        maxProgress: 100,
        progress: progressPercent,
        icon: '@mipmap/ic_launcher',
      );

      await flutterLocalNotificationsPlugin.show(
        task.notifId,
        task.fileName,
        body,
        NotificationDetails(android: androidDetails),
      );
    } catch (_) {}
  }

  Future<String> _getCookiesForUrl(String url) async {
    if (_activeTab.isIncognito) return '';
    try {
      CookieManager cookieManager = CookieManager.instance();
      List<Cookie> cookies = await cookieManager.getCookies(url: WebUri(url));
      return cookies.map((c) => '${c.name}=${c.value}').join('; ');
    } catch (_) {
      return '';
    }
  }

  HttpClient _createHighSpeedHttpClient() {
    HttpClient client = HttpClient()..badCertificateCallback = (cert, host, port) => true;
    client.connectionTimeout = const Duration(seconds: 20);
    client.idleTimeout = const Duration(seconds: 30);
    client.maxConnectionsPerHost = 32;
    client.autoUncompress = false;
    return client;
  }

  Future<void> _expandHlsVariantsIfAny(String masterUrl, String referer, String cookies, String pageTitle) async {
    try {
      HttpClient client = _createHighSpeedHttpClient();
      HttpClientRequest req = await client.getUrl(Uri.parse(masterUrl));
      req.headers.set('User-Agent', _currentUserAgent);
      if (referer.isNotEmpty) {
        req.headers.set('Referer', referer);
        try {
          req.headers.set('Origin', Uri.parse(referer).origin);
        } catch (_) {}
      }
      if (cookies.isNotEmpty) req.headers.set('Cookie', cookies);

      HttpClientResponse res = await req.close();
      if (res.statusCode >= 400) {
        client.close();
        return;
      }
      String content = await res.transform(utf8.decoder).join();
      client.close();

      if (content.contains('#EXT-X-STREAM-INF')) {
        List<String> lines = LineSplitter.split(content).toList();
        for (int i = 0; i < lines.length; i++) {
          if (lines[i].startsWith('#EXT-X-STREAM-INF') && i + 1 < lines.length && !lines[i + 1].startsWith('#')) {
            String infoLine = lines[i];
            String subUrl = Uri.parse(masterUrl).resolve(lines[i + 1].trim()).toString();

            String qualityLabel = 'HD';
            RegExp resRegex = RegExp(r'RESOLUTION=\d+x(\d+)');
            var resMatch = resRegex.firstMatch(infoLine);
            if (resMatch != null && resMatch.group(1) != null) {
              qualityLabel = '${resMatch.group(1)}p';
            }

            if (!detectedMediaList.any((m) => m.url == subUrl)) {
              String baseTitle = _getSmartTitleName('فيديو_$qualityLabel', pageTitle, '');
              String title = '${baseTitle}_$qualityLabel.mp4';
              if (mounted) {
                setState(() {
                  detectedMediaList.insert(
                    0,
                    DetectedMedia(
                      url: subUrl,
                      referer: referer,
                      title: title,
                      type: 'جودة $qualityLabel (MP4)',
                      quality: qualityLabel,
                      sizeText: qualityLabel,
                      isHls: true,
                    ),
                  );
                });
              }
            }
          }
        }
      }
    } catch (_) {}
  }

  Future<ServerFileInfo> _inspectUrlFromServer(String url, String referer, String cookies) async {
    bool isHls = url.toLowerCase().contains('.m3u8');
    HttpClient client = _createHighSpeedHttpClient();

    try {
      HttpClientRequest request = await client.getUrl(Uri.parse(url));
      request.followRedirects = true;
      request.maxRedirects = 10;
      request.headers.set('User-Agent', _currentUserAgent);
      if (referer.isNotEmpty) {
        request.headers.set('Referer', referer);
        try {
          request.headers.set('Origin', Uri.parse(referer).origin);
        } catch (_) {}
      }
      if (cookies.isNotEmpty) request.headers.set('Cookie', cookies);
      if (!isHls) request.headers.set('Range', 'bytes=0-0');

      HttpClientResponse response = await request.close();
      await response.drain();

      String finalUrl = response.redirects.isNotEmpty ? response.redirects.last.location.toString() : url;
      String contentType = response.headers.value(HttpHeaders.contentTypeHeader) ?? '';
      String disposition = response.headers.value('content-disposition') ?? '';
      String acceptRanges = response.headers.value('accept-ranges') ?? '';
      String contentRange = response.headers.value('content-range') ?? '';

      if (contentType.toLowerCase().contains('mpegurl') || finalUrl.toLowerCase().contains('.m3u8')) {
        isHls = true;
      }

      int totalBytes = 0;
      if (!isHls) {
        if (contentRange.contains('/')) {
          totalBytes = int.tryParse(contentRange.split('/').last) ?? 0;
        }
        if (totalBytes == 0) {
          totalBytes = response.contentLength > 1 ? response.contentLength : 0;
        }
      }

      bool supportsRanges = !isHls && (response.statusCode == 206 || acceptRanges.toLowerCase().contains('bytes'));

      String fileName = '';
      RegExp filenameRegex = RegExp(r'filename\*?=(?:UTF-8' + "'" + r')?"?([^";\r\n]+)"?', caseSensitive: false);
      var match = filenameRegex.firstMatch(disposition);
      if (match != null && match.group(1) != null) {
        fileName = Uri.decodeFull(match.group(1)!).trim();
      }

      if (fileName.isEmpty) {
        fileName = Uri.parse(finalUrl).pathSegments.isNotEmpty ? Uri.parse(finalUrl).pathSegments.last : '';
      }

      if (isHls) {
        String baseName = fileName.replaceAll(RegExp(r'\.m3u8.*', caseSensitive: false), '');
        if (baseName.isEmpty || baseName == 'index' || baseName == 'master' || baseName == 'playlist') {
          baseName = _getSmartTitleName('Video_${DateTime.now().millisecondsSinceEpoch % 10000}', _activeTab.title, '');
        }
        fileName = '$baseName.mp4';
      } else {
        String ext = _getExtensionFromMime(contentType, finalUrl);
        if (fileName.isEmpty || fileName.length < 3 || fileName.startsWith('videoplayback')) {
          fileName = _getSmartTitleName('DropFile_${DateTime.now().millisecondsSinceEpoch % 10000}$ext', _activeTab.title, ext);
        } else if (!fileName.contains('.') && ext.isNotEmpty) {
          fileName = '$fileName$ext';
        }
      }

      client.close();
      return ServerFileInfo(
        realFileName: fileName,
        contentLength: totalBytes,
        supportsRanges: supportsRanges,
        isHlsStream: isHls,
        mimeType: contentType,
        finalUrl: finalUrl,
      );
    } catch (_) {
      client.close();
      String ext = _getExtensionFromMime('', url);
      String baseName = _getSmartTitleName('File_${DateTime.now().millisecondsSinceEpoch % 10000}$ext', _activeTab.title, ext);
      return ServerFileInfo(
        realFileName: baseName,
        contentLength: 0,
        supportsRanges: false,
        isHlsStream: isHls,
        mimeType: 'application/octet-stream',
        finalUrl: url,
      );
    }
  }

  String _getExtensionFromMime(String mime, [String url = '']) {
    String m = mime.toLowerCase();
    String u = url.toLowerCase();
    if (m.contains('vtt') || u.contains('.vtt')) return '.vtt';
    if (m.contains('subrip') || u.contains('.srt')) return '.srt';
    if (m.contains('video/mp4') || m.contains('mpegurl') || m.contains('video/')) return '.mp4';
    if (m.contains('video/x-matroska') || m.contains('mkv')) return '.mkv';
    if (m.contains('video/webm')) return '.webm';
    if (m.contains('audio/mpeg') || u.contains('.mp3')) return '.mp3';
    if (m.contains('audio/mp4') || m.contains('m4a') || u.contains('.m4a')) return '.m4a';
    if (m.contains('application/zip') || u.contains('.zip')) return '.zip';
    if (m.contains('rar') || u.contains('.rar')) return '.rar';
    if (m.contains('android.package-archive') || u.contains('.apk')) return '.apk';
    if (m.contains('application/pdf') || u.contains('.pdf')) return '.pdf';
    return '.mp4';
  }

  Future<void> _scanPageForVideos() async {
    if (_activeTab.controller == null || _selectedIndex != 0 || _activeTab.isHome) return;
    try {
      String? title = await _activeTab.controller!.getTitle();
      if (title != null && title.isNotEmpty) _activeTab.title = title;
      await _activeTab.controller!.evaluateJavascript(source: _deepSnifferAndZeroAdScript);
    } catch (_) {}
  }

  void _registerDetectedUrl(String rawUrl, {String sourceTag = 'شبكة', String? customReferer, String? pageTitle, String? extra}) async {
    if (rawUrl.startsWith('blob:') || rawUrl.startsWith('data:')) return;
    String lower = rawUrl.toLowerCase();

    if ((lower.contains('.ts') && !lower.contains('.m3u8')) ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.css') ||
        lower.endsWith('.js')) {
      return;
    }

    if (detectedMediaList.any((item) => item.url == rawUrl)) return;

    String ref = (customReferer != null && customReferer.isNotEmpty) ? customReferer : _activeTab.url;
    String effectiveTitle = (pageTitle != null && pageTitle.isNotEmpty) ? pageTitle : _activeTab.title;
    bool isHls = lower.contains('.m3u8');
    bool isSub = lower.contains('.vtt') || lower.contains('.srt') || lower.contains('.ass');
    bool isAudio = lower.contains('.mp3') || lower.contains('.m4a') || lower.contains('.wav') || lower.contains('.aac');

    String ext = isSub
        ? (lower.contains('.srt') ? '.srt' : '.vtt')
        : isAudio
            ? (lower.contains('.m4a') ? '.m4a' : '.mp3')
            : '.mp4';

    String initialName = _getSmartTitleName(
      isSub
          ? "ترجمة_${extra ?? detectedMediaList.length + 1}$ext"
          : isAudio
              ? "صوت_${detectedMediaList.length + 1}$ext"
              : (isHls ? "فيديو_MP4_${detectedMediaList.length + 1}.mp4" : (rawUrl.split('/').last.split('?').first)),
      effectiveTitle,
      ext,
    );

    if (initialName.isEmpty || initialName.length < 3 || !initialName.contains('.')) {
      initialName = "ملف_مكتشف_${detectedMediaList.length + 1}$ext";
    }

    var media = DetectedMedia(
      url: rawUrl,
      referer: ref,
      title: initialName,
      type: isSub ? 'ملف ترجمة مرتبط (${extra ?? "CC"})' : (isAudio ? 'ملف صوتي' : (isHls ? 'بث HLS -> MP4' : sourceTag)),
      isHls: isHls,
      isSubtitle: isSub,
      sizeText: isSub ? 'ترجمة' : 'جاري الفحص...',
    );

    if (mounted) {
      setState(() {
        detectedMediaList.insert(0, media);
      });
    }

    if (isSub) return;

    String cookies = await _getCookiesForUrl(rawUrl);
    if (isHls) {
      await _expandHlsVariantsIfAny(rawUrl, ref, cookies, effectiveTitle);
    }

    ServerFileInfo info = await _inspectUrlFromServer(rawUrl, ref, cookies);
    if (mounted) {
      setState(() {
        if (!_smartAutoRename || effectiveTitle.isEmpty) {
          media.title = info.realFileName;
        }
        media.isHls = info.isHlsStream;
        media.sizeText = info.isHlsStream
            ? 'MP4 متكامل'
            : (info.contentLength > 0 ? formatBytes(info.contentLength) : 'تدفق مباشر');
      });
    }
  }

  Future<void> _showPreDownloadDialog(String url, {String? suggestedName, String? customReferer}) async {
    String referer = customReferer ?? _activeTab.url;
    String cookies = await _getCookiesForUrl(url);

    TextEditingController nameCtrl = TextEditingController(text: suggestedName ?? 'جاري جلب الاسم...');
    String sizeDisplay = 'جاري الفحص...';
    String modeDisplay = 'جاري الاتصال بالسيرفر...';
    ServerFileInfo? inspectedInfo;
    bool isFetching = true;
    bool saveToVault = false;

    if (!mounted) return;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            if (isFetching) {
              isFetching = false;
              _inspectUrlFromServer(url, referer, cookies).then((info) {
                inspectedInfo = info;
                if (context.mounted) {
                  setDialogState(() {
                    if (suggestedName == null || suggestedName.startsWith('فيديو_') || suggestedName.startsWith('ملف_')) {
                      nameCtrl.text = info.realFileName;
                    }
                    sizeDisplay = info.isHlsStream
                        ? 'فيديو متكامل (تجميع MP4)'
                        : (info.contentLength > 0 ? formatBytes(info.contentLength) : 'حجم ديناميكي');
                    modeDisplay = info.isHlsStream
                        ? 'محرك تجميع مقاطع HLS إلى MP4'
                        : (info.supportsRanges ? 'تسريع فائق ($_threadsCount مسارات متوازية)' : 'تدفق مباشر عالي السرعة');
                  });
                }
              });
            }

            Color fileColor = _getMediaColor(nameCtrl.text);
            IconData fileIcon = _getMediaIcon(nameCtrl.text);

            return AlertDialog(
              backgroundColor: const Color(0xFF0D1322),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
                side: BorderSide(color: fileColor, width: 1.2),
              ),
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: fileColor.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(fileIcon, color: fileColor, size: 22),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text('إعدادات التحميل الذكي', style: GoogleFonts.cairo(fontSize: 17, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('اسم الملف:', style: GoogleFonts.cairo(fontSize: 11, color: Colors.grey[400])),
                    const SizedBox(height: 5),
                    TextField(
                      controller: nameCtrl,
                      textDirection: TextDirection.ltr,
                      onChanged: (_) => setDialogState(() {}),
                      style: const TextStyle(fontSize: 13),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: const Color(0xFF04070E),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _infoRow(Icons.sd_storage_outlined, 'الحجم:', sizeDisplay, valueColor: fileColor),
                    const SizedBox(height: 8),
                    _infoRow(Icons.bolt_rounded, 'المحرك:', modeDisplay, valueColor: Colors.greenAccent),
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      activeColor: _accentColor,
                      title: Text('حفظ في الخزنة الخاصة (PIN)', style: GoogleFonts.cairo(fontSize: 12, fontWeight: FontWeight.bold)),
                      value: saveToVault,
                      onChanged: (val) => setDialogState(() => saveToVault = val ?? false),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text('إلغاء', style: GoogleFonts.cairo(color: Colors.grey[400])),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _accentColor,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: const Icon(Icons.rocket_launch_rounded, size: 18),
                  label: Text('بدء التحميل', style: GoogleFonts.cairo(fontWeight: FontWeight.bold)),
                  onPressed: () {
                    String finalName = nameCtrl.text.trim();
                    if (finalName.isEmpty) finalName = 'video_${DateTime.now().millisecondsSinceEpoch}.mp4';
                    Navigator.pop(ctx);

                    _showVideoAdThenDownload(() {
                      _enqueueOrStartDownload(
                        url: inspectedInfo?.finalUrl ?? url,
                        referer: referer,
                        cookies: cookies,
                        fileName: finalName,
                        knownSize: inspectedInfo?.contentLength ?? 0,
                        supportsRanges: inspectedInfo?.supportsRanges ?? false,
                        isHls: inspectedInfo?.isHlsStream ?? url.toLowerCase().contains('.m3u8'),
                        isPrivate: saveToVault,
                      );
                    });
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _infoRow(IconData icon, String label, String value, {Color? valueColor}) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: const Color(0xFF04070E), borderRadius: BorderRadius.circular(10)),
      child: Row(
        children: [
          Icon(icon, size: 18, color: Colors.grey[400]),
          const SizedBox(width: 8),
          Text(label, style: GoogleFonts.cairo(fontSize: 12, color: Colors.grey[400])),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              value,
              style: GoogleFonts.cairo(fontSize: 12, fontWeight: FontWeight.bold, color: valueColor ?? Colors.white),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  void _processNextInQueue() {
    if (!_queueModeEnabled) return;
    bool hasActive = downloadsList.any((d) => d.status == 'downloading');
    if (hasActive) return;

    try {
      var nextTask = downloadsList.lastWhere((d) => d.status == 'queued');
      _enqueueOrStartDownload(
        url: nextTask.url,
        referer: nextTask.referer,
        cookies: nextTask.cookies,
        fileName: nextTask.fileName,
        knownSize: nextTask.totalBytes,
        supportsRanges: true,
        isHls: nextTask.isHls,
        isPrivate: nextTask.isPrivate,
        existingTask: nextTask,
        forceStartNow: true,
      );
    } catch (_) {}
  }

  Future<void> _enqueueOrStartDownload({
    required String url,
    required String referer,
    required String cookies,
    required String fileName,
    int knownSize = 0,
    bool supportsRanges = false,
    bool isHls = false,
    bool isPrivate = false,
    DownloadTaskModel? existingTask,
    bool forceStartNow = false,
  }) async {
    String cleanName = fileName.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_');
    if (!cleanName.contains('.')) cleanName += '.mp4';

    String cat = _detectCategory(cleanName);
    String targetDirPath = await _resolveTargetDirectory(cat);
    Directory saveDir = Directory(targetDirPath);
    if (!await saveDir.exists()) {
      await saveDir.create(recursive: true);
    }
    String savePath = "${saveDir.path}/$cleanName";
    String domain = 'Web';
    try {
      domain = Uri.parse(referer.isNotEmpty ? referer : url).host.replaceAll('www.', '');
    } catch (_) {}

    bool shouldQueue = _queueModeEnabled && !forceStartNow && downloadsList.any((d) => d.status == 'downloading' && d.id != existingTask?.id);

    DownloadTaskModel task = existingTask ??
        DownloadTaskModel(
          notifId: DateTime.now().millisecondsSinceEpoch % 100000,
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          fileName: cleanName,
          url: url,
          referer: referer,
          cookies: cookies,
          savePath: savePath,
          category: cat,
          sourceDomain: domain,
          isHls: isHls,
          isPrivate: isPrivate,
          totalBytes: knownSize,
          chunkProgress: List.filled(_threadsCount, 0),
        );

    task.isPaused = false;
    task.isCancelled = false;
    task.errorMessage = '';
    task.activeClients.clear();

    if (shouldQueue) {
      task.status = 'queued';
      if (existingTask == null) {
        setState(() {
          downloadsList.insert(0, task);
        });
      } else {
        setState(() {});
      }
      await _saveDownloadsToDisk();
      _updateNotification(task);
      return;
    }

    task.status = 'downloading';
    if (existingTask == null) {
      setState(() {
        downloadsList.insert(0, task);
      });
    } else {
      setState(() {});
    }
    await _saveDownloadsToDisk();
    _updateNotification(task);
    _syncForegroundKeepAliveService();

    int lastBytes = task.downloadedBytes;
    int ticks = 0;
    Timer speedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (task.status == 'downloading' && mounted) {
        setState(() {
          task.speedBytesPerSec = (task.downloadedBytes - lastBytes).toDouble().clamp(0, double.infinity);
          lastBytes = task.downloadedBytes;
        });
        _updateNotification(task);
        ticks++;
        if (ticks % 3 == 0) {
          _saveDownloadsToDisk();
        }
      }
    });

    try {
      if (task.isHls) {
        await _downloadAndMergeHlsStream(task);
      } else if (!supportsRanges || task.totalBytes <= 1048576) {
        await _downloadSingleStream(task);
      } else {
        await _downloadMultiStream(task);
      }

      speedTimer.cancel();
      if (!task.isPaused && !task.isCancelled && mounted) {
        if (_vibrateOnComplete) HapticFeedback.mediumImpact();
        setState(() {
          task.status = 'completed';
          if (task.totalBytes > 0) task.downloadedBytes = task.totalBytes;
          task.speedBytesPerSec = 0;
          _totalDownloadedMonthBytes += task.downloadedBytes;
          if (_autoRemoveCompleted) {
            downloadsList.remove(task);
          }
        });
        await _saveDownloadsToDisk();
        _updateNotification(task);
        _syncForegroundKeepAliveService();
        if (!task.isPrivate) _scanMediaFileInGallery(task.savePath);
        _processNextInQueue();
      }
    } catch (e) {
      speedTimer.cancel();
      if (task.isPaused || task.isCancelled) {
        _syncForegroundKeepAliveService();
        return;
      }
      if (mounted) {
        setState(() {
          task.status = 'error';
          task.errorMessage = 'توقف مؤقت بسبب الشبكة';
          task.speedBytesPerSec = 0;
        });
        await _saveDownloadsToDisk();
        _updateNotification(task);
        _syncForegroundKeepAliveService();
        _processNextInQueue();
      }
    }
  }

  Future<void> _downloadAndMergeHlsStream(DownloadTaskModel task) async {
    Future<String> fetchTextWithRetry(String targetUrl) async {
      for (int attempt = 0; attempt < 5; attempt++) {
        try {
          HttpClient client = _createHighSpeedHttpClient();
          task.activeClients.add(client);
          HttpClientRequest req = await client.getUrl(Uri.parse(targetUrl));
          req.followRedirects = true;
          req.headers.set('User-Agent', _currentUserAgent);
          if (task.referer.isNotEmpty) {
            req.headers.set('Referer', task.referer);
            try {
              req.headers.set('Origin', Uri.parse(task.referer).origin);
            } catch (_) {}
          }
          if (task.cookies.isNotEmpty) req.headers.set('Cookie', task.cookies);
          HttpClientResponse res = await req.close();
          if (res.statusCode >= 400) throw Exception('HTTP ${res.statusCode}');
          String content = await res.transform(utf8.decoder).join();
          client.close();
          return content;
        } catch (e) {
          if (attempt == 4) rethrow;
          await Future.delayed(const Duration(seconds: 2));
        }
      }
      throw Exception('Failed to fetch playlist');
    }

    String playlistUrl = task.url;
    String m3u8Content = await fetchTextWithRetry(playlistUrl);

    if (m3u8Content.contains('#EXT-X-STREAM-INF')) {
      List<String> lines = LineSplitter.split(m3u8Content).toList();
      String bestSubUrl = '';
      int highestBandwidth = 0;

      for (int i = 0; i < lines.length; i++) {
        if (lines[i].startsWith('#EXT-X-STREAM-INF') && i + 1 < lines.length && !lines[i + 1].startsWith('#')) {
          RegExp bwRegex = RegExp(r'BANDWIDTH=(\d+)');
          var match = bwRegex.firstMatch(lines[i]);
          int bw = int.tryParse(match?.group(1) ?? '0') ?? 0;
          if (bw >= highestBandwidth) {
            highestBandwidth = bw;
            bestSubUrl = Uri.parse(playlistUrl).resolve(lines[i + 1].trim()).toString();
          }
        }
      }
      if (bestSubUrl.isNotEmpty) {
        playlistUrl = bestSubUrl;
        m3u8Content = await fetchTextWithRetry(playlistUrl);
      }
    }

    List<String> segmentUrls = [];
    for (String line in LineSplitter.split(m3u8Content)) {
      String trimmed = line.trim();
      if (trimmed.isNotEmpty && !trimmed.startsWith('#')) {
        segmentUrls.add(Uri.parse(playlistUrl).resolve(trimmed).toString());
      }
    }

    if (segmentUrls.isEmpty) {
      throw Exception('قائمة البث فارغة');
    }

    task.totalSegments = segmentUrls.length;
    int startFromSegment = task.completedSegments.clamp(0, segmentUrls.length);

    File finalVideoFile = File(task.savePath);
    bool resumeAppend = startFromSegment > 0 && await finalVideoFile.exists();
    if (!resumeAppend) {
      startFromSegment = 0;
      task.completedSegments = 0;
      task.downloadedBytes = 0;
    }

    IOSink sink = finalVideoFile.openWrite(mode: resumeAppend ? FileMode.writeOnlyAppend : FileMode.writeOnly);

    Future<List<int>> downloadSegmentWithRetry(String segUrl) async {
      for (int attempt = 0; attempt < 5; attempt++) {
        if (task.isPaused || task.isCancelled) return [];
        HttpClient? segClient;
        try {
          segClient = _createHighSpeedHttpClient();
          task.activeClients.add(segClient);

          HttpClientRequest req = await segClient.getUrl(Uri.parse(segUrl));
          req.followRedirects = true;
          req.headers.set('User-Agent', _currentUserAgent);
          if (task.referer.isNotEmpty) {
            req.headers.set('Referer', task.referer);
            try {
              req.headers.set('Origin', Uri.parse(task.referer).origin);
            } catch (_) {}
          }
          if (task.cookies.isNotEmpty) req.headers.set('Cookie', task.cookies);

          HttpClientResponse res = await req.close();
          if (res.statusCode >= 400) throw Exception('HTTP ${res.statusCode}');

          BytesBuilder builder = BytesBuilder(copy: false);
          await for (var chunk in res) {
            if (task.isPaused || task.isCancelled) {
              segClient.close(force: true);
              return [];
            }
            builder.add(chunk);
            task.downloadedBytes += chunk.length;
            if (_speedLimitKBps > 0) {
              await Future.delayed(Duration(milliseconds: (chunk.length / _speedLimitKBps).round()));
            }
          }
          segClient.close();
          return builder.takeBytes();
        } catch (e) {
          segClient?.close(force: true);
          if (attempt == 4) rethrow;
          await Future.delayed(const Duration(seconds: 1));
        }
      }
      return [];
    }

    for (int i = startFromSegment; i < segmentUrls.length; i += _threadsCount) {
      if (task.isPaused || task.isCancelled) {
        await sink.close();
        return;
      }

      int end = (i + _threadsCount < segmentUrls.length) ? i + _threadsCount : segmentUrls.length;
      List<String> batch = segmentUrls.sublist(i, end);

      List<List<int>> downloadedChunks = await Future.wait(batch.map((u) => downloadSegmentWithRetry(u)));
      for (var data in downloadedChunks) {
        if (data.isNotEmpty) {
          sink.add(data);
          task.completedSegments++;
        }
      }
      await sink.flush();
      if (mounted) setState(() {});
    }

    await sink.close();
    task.totalBytes = task.downloadedBytes;
  }

  Future<void> _downloadSingleStream(DownloadTaskModel task) async {
    HttpClient client = _createHighSpeedHttpClient();
    task.activeClients.add(client);

    File outFile = File(task.savePath);
    int existingLen = await outFile.exists() ? await outFile.length() : 0;
    task.downloadedBytes = existingLen;

    HttpClientRequest request = await client.getUrl(Uri.parse(task.url));
    request.followRedirects = true;
    request.maxRedirects = 10;
    request.headers.set('User-Agent', _currentUserAgent);
    request.headers.set('Accept', '*/*');
    request.headers.set('Connection', 'keep-alive');
    if (task.referer.isNotEmpty) {
      request.headers.set('Referer', task.referer);
      try {
        request.headers.set('Origin', Uri.parse(task.referer).origin);
      } catch (_) {}
    }
    if (task.cookies.isNotEmpty) request.headers.set('Cookie', task.cookies);
    if (existingLen > 0) {
      request.headers.set('Range', 'bytes=$existingLen-');
    }

    HttpClientResponse response = await request.close();
    if (response.statusCode >= 400) {
      throw Exception('HTTP ${response.statusCode}');
    }

    bool appendMode = response.statusCode == 206 && existingLen > 0;
    if (!appendMode) {
      existingLen = 0;
      task.downloadedBytes = 0;
      if (response.contentLength > 0) {
        task.totalBytes = response.contentLength;
      }
    } else if (task.totalBytes == 0 && response.contentLength > 0) {
      task.totalBytes = existingLen + response.contentLength;
    }

    RandomAccessFile raf = await outFile.open(mode: appendMode ? FileMode.append : FileMode.write);
    BytesBuilder writeBuffer = BytesBuilder(copy: false);

    await for (List<int> chunk in response) {
      if (task.isPaused || task.isCancelled) {
        if (writeBuffer.isNotEmpty) await raf.writeFrom(writeBuffer.takeBytes());
        await raf.close();
        client.close(force: true);
        return;
      }
      writeBuffer.add(chunk);
      task.downloadedBytes += chunk.length;
      if (writeBuffer.length >= 65536) {
        await raf.writeFrom(writeBuffer.takeBytes());
      }
      if (_speedLimitKBps > 0) {
        await Future.delayed(Duration(milliseconds: (chunk.length / _speedLimitKBps).round()));
      }
    }

    if (writeBuffer.isNotEmpty) {
      await raf.writeFrom(writeBuffer.takeBytes());
    }
    await raf.flush();
    await raf.close();
    client.close();
  }

  Future<void> _downloadMultiStream(DownloadTaskModel task) async {
    int chunks = _threadsCount;
    if (task.chunkProgress.length != chunks) {
      task.chunkProgress = List.filled(chunks, 0);
    }
    int totalSize = task.totalBytes;
    int chunkSize = (totalSize / chunks).ceil();
    List<Future<void>> workers = [];
    List<String> tempFiles = [];

    for (int i = 0; i < chunks; i++) {
      int start = i * chunkSize;
      int end = (i == chunks - 1) ? totalSize - 1 : (start + chunkSize - 1);
      String tempPath = "${task.savePath}_part$i";
      tempFiles.add(tempPath);

      workers.add(() async {
        File partFile = File(tempPath);
        int partExisting = await partFile.exists() ? await partFile.length() : 0;
        task.chunkProgress[i] = partExisting;

        int currentStart = start + partExisting;
        if (currentStart > end) return;

        for (int attempt = 0; attempt < 5; attempt++) {
          if (task.isPaused || task.isCancelled) return;
          HttpClient? client;
          try {
            client = _createHighSpeedHttpClient();
            task.activeClients.add(client);

            int resumeFrom = start + task.chunkProgress[i];
            if (resumeFrom > end) return;

            HttpClientRequest req = await client.getUrl(Uri.parse(task.url));
            req.followRedirects = true;
            req.headers.set('User-Agent', _currentUserAgent);
            req.headers.set('Connection', 'keep-alive');
            if (task.referer.isNotEmpty) {
              req.headers.set('Referer', task.referer);
              try {
                req.headers.set('Origin', Uri.parse(task.referer).origin);
              } catch (_) {}
            }
            if (task.cookies.isNotEmpty) req.headers.set('Cookie', task.cookies);
            req.headers.set('Range', 'bytes=$resumeFrom-$end');

            HttpClientResponse res = await req.close();
            if (res.statusCode >= 400) throw Exception('HTTP ${res.statusCode}');

            RandomAccessFile raf = await partFile.open(mode: FileMode.append);
            BytesBuilder buffer = BytesBuilder(copy: false);

            await for (List<int> data in res) {
              if (task.isPaused || task.isCancelled) {
                if (buffer.isNotEmpty) await raf.writeFrom(buffer.takeBytes());
                await raf.close();
                client.close(force: true);
                return;
              }
              buffer.add(data);
              task.chunkProgress[i] += data.length;
              task.downloadedBytes = task.chunkProgress.reduce((a, b) => a + b);
              if (buffer.length >= 65536) {
                await raf.writeFrom(buffer.takeBytes());
              }
              if (_speedLimitKBps > 0) {
                await Future.delayed(Duration(milliseconds: (data.length / (_speedLimitKBps / chunks)).round()));
              }
            }
            if (buffer.isNotEmpty) await raf.writeFrom(buffer.takeBytes());
            await raf.flush();
            await raf.close();
            client.close();
            return;
          } catch (e) {
            client?.close(force: true);
            if (attempt == 4) rethrow;
            await Future.delayed(const Duration(seconds: 2));
          }
        }
      }());
    }

    await Future.wait(workers);

    if (!task.isPaused && !task.isCancelled) {
      File finalFile = File(task.savePath);
      IOSink finalSink = finalFile.openWrite(mode: FileMode.writeOnly);
      for (String tp in tempFiles) {
        File tf = File(tp);
        if (await tf.exists()) {
          await finalSink.addStream(tf.openRead());
          await tf.delete();
        }
      }
      await finalSink.flush();
      await finalSink.close();
    }
  }

  void _pauseDownload(DownloadTaskModel task) {
    task.isPaused = true;
    task.status = 'paused';
    task.speedBytesPerSec = 0;
    for (var c in task.activeClients) {
      try {
        c.close(force: true);
      } catch (_) {}
    }
    task.activeClients.clear();
    _saveDownloadsToDisk();
    _updateNotification(task);
    _syncForegroundKeepAliveService();
    setState(() {});
    _processNextInQueue();
  }

  void _cancelAndDeleteDownload(DownloadTaskModel task) async {
    task.isCancelled = true;
    for (var c in task.activeClients) {
      try {
        c.close(force: true);
      } catch (_) {}
    }
    await flutterLocalNotificationsPlugin.cancel(task.notifId);
    setState(() {
      downloadsList.remove(task);
    });
    await _saveDownloadsToDisk();
    _syncForegroundKeepAliveService();
    for (int i = 0; i < 16; i++) {
      File tf = File("${task.savePath}_part$i");
      if (await tf.exists()) await tf.delete();
    }
    File mainFile = File(task.savePath);
    if (await mainFile.exists()) await mainFile.delete();
    _processNextInQueue();
  }

  Future<void> _showFileHashDialog(DownloadTaskModel task) async {
    File f = File(task.savePath);
    if (!await f.exists()) return;
    showDialog(
      context: context,
      builder: (ctx) => FutureBuilder<List<String>>(
        future: () async {
          final bytes = await f.readAsBytes();
          return [md5.convert(bytes).toString(), sha256.convert(bytes).toString()];
        }(),
        builder: (context, snap) {
          return AlertDialog(
            backgroundColor: const Color(0xFF0D1322),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Text('فحص بصمة الملف (Checksum)', style: GoogleFonts.cairo(fontSize: 16, fontWeight: FontWeight.bold)),
            content: !snap.hasData
                ? SizedBox(height: 60, child: Center(child: CircularProgressIndicator(color: _accentColor)))
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('MD5:', style: GoogleFonts.cairo(fontSize: 12, color: _accentColor, fontWeight: FontWeight.bold)),
                      SelectableText(snap.data![0], style: const TextStyle(fontSize: 11, color: Colors.white70)),
                      const SizedBox(height: 10),
                      Text('SHA-256:', style: GoogleFonts.cairo(fontSize: 12, color: Colors.greenAccent, fontWeight: FontWeight.bold)),
                      SelectableText(snap.data![1], style: const TextStyle(fontSize: 11, color: Colors.white70)),
                    ],
                  ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text('إغلاق', style: GoogleFonts.cairo(color: _accentColor))),
            ],
          );
        },
      ),
    );
  }

  void _showBatchRenameDialog() {
    TextEditingController prefixCtrl = TextEditingController(text: 'الحلقة_');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0D1322),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text('إعادة التسمية الجماعية للملفات', style: GoogleFonts.cairo(fontSize: 16, fontWeight: FontWeight.bold)),
        content: TextField(
          controller: prefixCtrl,
          style: GoogleFonts.cairo(fontSize: 13),
          decoration: InputDecoration(
            labelText: 'البادئة الموحدة (مثال: الحلقة_)',
            filled: true,
            fillColor: const Color(0xFF04070E),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('إلغاء', style: GoogleFonts.cairo(color: Colors.grey))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: _accentColor, foregroundColor: Colors.black),
            onPressed: () async {
              String prefix = prefixCtrl.text.trim();
              if (prefix.isNotEmpty) {
                int counter = 1;
                for (var task in downloadsList.reversed) {
                  String ext = task.fileName.contains('.') ? '.${task.fileName.split('.').last}' : '.mp4';
                  String newName = '$prefix${counter.toString().padLeft(2, '0')}$ext';
                  File oldF = File(task.savePath);
                  if (await oldF.exists()) {
                    String newPath = '${oldF.parent.path}/$newName';
                    await oldF.rename(newPath);
                  }
                  task.fileName = newName;
                  counter++;
                }
                await _saveDownloadsToDisk();
                if (mounted) setState(() {});
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: Text('تطبيق على الكل', style: GoogleFonts.cairo(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  void _showBatchUrlImportDialog() {
    TextEditingController urlsCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0D1322),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text('استيراد روابط متعددة دفعة واحدة', style: GoogleFonts.cairo(fontSize: 16, fontWeight: FontWeight.bold)),
        content: TextField(
          controller: urlsCtrl,
          maxLines: 6,
          textDirection: TextDirection.ltr,
          style: const TextStyle(fontSize: 12),
          decoration: InputDecoration(
            hintText: 'ضع كل رابط في سطر مستقل...\nhttps://example.com/video1.mp4\nhttps://example.com/video2.mp4',
            filled: true,
            fillColor: const Color(0xFF04070E),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('إلغاء', style: GoogleFonts.cairo(color: Colors.grey))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: _accentColor, foregroundColor: Colors.black),
            onPressed: () {
              List<String> lines = LineSplitter.split(urlsCtrl.text).map((e) => e.trim()).where((e) => e.startsWith('http')).toList();
              Navigator.pop(ctx);
              for (int i = 0; i < lines.length; i++) {
                _enqueueOrStartDownload(
                  url: lines[i],
                  referer: '',
                  cookies: '',
                  fileName: 'Batch_File_${i + 1}.mp4',
                  isHls: lines[i].toLowerCase().contains('.m3u8'),
                );
              }
              setState(() => _selectedIndex = 1);
            },
            child: Text('بدء تحميل الكل', style: GoogleFonts.cairo(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  void _showAddBookmarkDialog() {
    TextEditingController titleCtrl = TextEditingController();
    TextEditingController urlCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0D1322),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text('إضافة موقع إلى المفضلة', style: GoogleFonts.cairo(fontSize: 16, fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleCtrl,
              style: GoogleFonts.cairo(fontSize: 13),
              decoration: InputDecoration(
                hintText: 'اسم الموقع (مثال: موقعي المفضل)',
                filled: true,
                fillColor: const Color(0xFF04070E),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: urlCtrl,
              textDirection: TextDirection.ltr,
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                hintText: 'https://example.com',
                filled: true,
                fillColor: const Color(0xFF04070E),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('إلغاء', style: GoogleFonts.cairo(color: Colors.grey))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: _accentColor, foregroundColor: Colors.black),
            onPressed: () {
              String t = titleCtrl.text.trim();
              String u = urlCtrl.text.trim();
              if (t.isNotEmpty && u.isNotEmpty) {
                if (!u.startsWith('http')) u = 'https://$u';
                setState(() => _bookmarks.add({'title': t, 'url': u}));
                _saveDownloadsToDisk();
              }
              Navigator.pop(ctx);
            },
            child: Text('حفظ', style: GoogleFonts.cairo(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  void _showRefreshLinkDialog(DownloadTaskModel task) {
    TextEditingController linkCtrl = TextEditingController(text: task.url);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0D1322),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text('تحديث رابط التحميل المنتهي', style: GoogleFonts.cairo(fontSize: 16, fontWeight: FontWeight.bold)),
        content: TextField(
          controller: linkCtrl,
          textDirection: TextDirection.ltr,
          style: const TextStyle(fontSize: 12),
          decoration: InputDecoration(
            hintText: 'ألصق الرابط الجديد هنا...',
            filled: true,
            fillColor: const Color(0xFF04070E),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('إلغاء', style: GoogleFonts.cairo(color: Colors.grey))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: _accentColor, foregroundColor: Colors.black),
            onPressed: () {
              if (linkCtrl.text.trim().isNotEmpty) {
                task.url = linkCtrl.text.trim();
                Navigator.pop(ctx);
                _enqueueOrStartDownload(
                  url: task.url,
                  referer: task.referer,
                  cookies: task.cookies,
                  fileName: task.fileName,
                  knownSize: task.totalBytes,
                  supportsRanges: true,
                  isHls: task.isHls,
                  existingTask: task,
                  forceStartNow: true,
                );
              }
            },
            child: Text('تحديث واستئناف', style: GoogleFonts.cairo(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  Future<void> _extractAudioFromVideo(DownloadTaskModel videoTask) async {
    File src = File(videoTask.savePath);
    if (!await src.exists()) return;
    String audioName = videoTask.fileName.replaceAll(RegExp(r'\.[^.]+$'), '.m4a');
    String audioPath = '${src.parent.path}/$audioName';
    await src.copy(audioPath);

    var audioTask = DownloadTaskModel(
      notifId: DateTime.now().millisecondsSinceEpoch % 100000,
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      fileName: audioName,
      url: videoTask.url,
      referer: videoTask.referer,
      cookies: '',
      savePath: audioPath,
      category: 'audio',
      sourceDomain: videoTask.sourceDomain,
      totalBytes: videoTask.downloadedBytes,
      downloadedBytes: videoTask.downloadedBytes,
      status: 'completed',
      isPrivate: videoTask.isPrivate,
      chunkProgress: [],
    );

    setState(() {
      downloadsList.insert(0, audioTask);
      _selectedCategory = 'audio';
    });
    await _saveDownloadsToDisk();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تم استخراج الملف الصوتي: $audioName', style: GoogleFonts.cairo())),
      );
    }
  }

  void _openInBuiltInPlayer(DownloadTaskModel task) async {
    File f = File(task.savePath);
    if (!await f.exists()) {
      OpenFilex.open(task.savePath);
      return;
    }
    String? matchingSubPath;
    String baseName = task.savePath.replaceAll(RegExp(r'\.[^.]+$'), '');
    for (String ext in ['.srt', '.vtt']) {
      if (await File('$baseName$ext').exists()) {
        matchingSubPath = '$baseName$ext';
        break;
      }
    }
    if (matchingSubPath == null) {
      try {
        var subTask = downloadsList.firstWhere((d) => d.status == 'completed' && (d.fileName.endsWith('.srt') || d.fileName.endsWith('.vtt')));
        if (await File(subTask.savePath).exists()) matchingSubPath = subTask.savePath;
      } catch (_) {}
    }

    if (!mounted) return;

    // قائمة التشغيل: كل الفيديوهات المكتملة في نفس المجلد (مرتبة طبيعياً)
    final String dirPath = task.savePath.contains('/') ? task.savePath.substring(0, task.savePath.lastIndexOf('/')) : '';
    final List<DownloadTaskModel> playlist = downloadsList.where((d) {
      if (d.category != 'video' || d.status != 'completed') return false;
      if (d.isPrivate != task.isPrivate) return false;
      if (!d.savePath.startsWith('$dirPath/')) return false;
      return !d.savePath.substring(dirPath.length + 1).contains('/');
    }).toList();
    playlist.sort((a, b) => proNaturalCompare(a.fileName, b.fileName));
    if (!playlist.contains(task)) playlist.add(task);
    final int startIndex = playlist.indexOf(task);
    final List<ProPlayerItem> items = playlist.map((d) {
      return ProPlayerItem(
        title: d.fileName,
        path: d.savePath,
        subtitlePath: identical(d, task) ? matchingSubPath : null,
        startPositionMs: d.lastPlaybackPositionMs,
      );
    }).toList();

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ProPlayerScreen(
          items: items,
          startIndex: startIndex,
          accentColor: _accentColor,
          onPositionChanged: (int idx, int posMs) {
            if (idx < 0 || idx >= playlist.length) return;
            playlist[idx].lastPlaybackPositionMs = posMs;
            _saveDownloadsToDisk();
          },
        ),
      ),
    );
  }

  Future<void> _toggleLocalWifiServer() async {
    if (_localWifiServer != null) {
      await _stopLocalWifiServer();
      return;
    }
    try {
      String localIp = '192.168.1.x';
      for (var interface in await NetworkInterface.list()) {
        for (var addr in interface.addresses) {
          if (addr.type == InternetAddressType.IPv4 && !addr.isLoopback) {
            localIp = addr.address;
            break;
          }
        }
      }

      _localWifiServer = await HttpServer.bind(InternetAddress.anyIPv4, 8080);
      setState(() {
        _localServerAddress = 'http://$localIp:8080';
      });

      _localWifiServer!.listen((HttpRequest request) async {
        String path = Uri.decodeComponent(request.uri.path);
        if (path == '/' || path.isEmpty) {
          String html = '''
          <!DOCTYPE html><html dir="rtl" lang="ar"><head><meta charset="utf-8">
          <title>Drop Download Wi-Fi Transfer</title>
          <style>body{font-family:sans-serif;background:#070B14;color:#fff;padding:24px;}
          .card{background:#111827;padding:16px;margin:10px 0;border-radius:12px;display:flex;justify-content:space-between;align-items:center;}
          a{background:#00E5FF;color:#000;padding:8px 16px;border-radius:8px;text-decoration:none;font-weight:bold;}</style></head>
          <body><h2>مشاركة ملفات Drop Download عبر الواي فاي</h2>
          ${downloadsList.where((d) => d.status == 'completed' && !d.isPrivate).map((d) => '<div class="card"><span>${d.fileName} (${formatBytes(d.downloadedBytes)})</span><a href="/file/${Uri.encodeComponent(d.id)}">تنزيل للكمبيوتر</a></div>').join('')}
          </body></html>''';
          request.response.headers.contentType = ContentType.html;
          request.response.write(html);
          await request.response.close();
        } else if (path.startsWith('/file/')) {
          String taskId = path.replaceFirst('/file/', '');
          try {
            var targetTask = downloadsList.firstWhere((d) => d.id == taskId);
            File f = File(targetTask.savePath);
            if (await f.exists()) {
              request.response.headers.set('Content-Disposition', 'attachment; filename="${targetTask.fileName}"');
              await request.response.addStream(f.openRead());
            }
          } catch (_) {}
          await request.response.close();
        }
      });
    } catch (_) {}
  }

  Future<void> _stopLocalWifiServer() async {
    await _localWifiServer?.close(force: true);
    _localWifiServer = null;
    if (mounted) {
      setState(() => _localServerAddress = null);
    }
  }

  void _promptVaultPin() {
    if (_vaultUnlocked) {
      setState(() {
        _vaultUnlocked = false;
        if (_selectedCategory == 'vault') _selectedCategory = 'all';
      });
      return;
    }
    TextEditingController pinCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0D1322),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: [
            Icon(Icons.lock_rounded, color: _accentColor),
            const SizedBox(width: 8),
            Text('فتح الخزنة الخاصة', style: GoogleFonts.cairo(fontSize: 16, fontWeight: FontWeight.bold)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('أدخل رمز PIN المكون من 4 أرقام:', style: GoogleFonts.cairo(fontSize: 12, color: Colors.grey[400])),
            const SizedBox(height: 10),
            TextField(
              controller: pinCtrl,
              keyboardType: TextInputType.number,
              obscureText: true,
              maxLength: 4,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 20, letterSpacing: 8),
              decoration: InputDecoration(
                filled: true,
                fillColor: const Color(0xFF04070E),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('إلغاء', style: GoogleFonts.cairo(color: Colors.grey))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: _accentColor, foregroundColor: Colors.black),
            onPressed: () {
              if (pinCtrl.text == _vaultPin) {
                Navigator.pop(ctx);
                setState(() {
                  _vaultUnlocked = true;
                  _selectedCategory = 'vault';
                });
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('رمز PIN غير صحيح!', style: GoogleFonts.cairo())),
                );
              }
            },
            child: Text('فتح', style: GoogleFonts.cairo(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  void _showChangeVaultPinDialog() {
    TextEditingController newPinCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0D1322),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text('تغيير رمز الخزنة (PIN)', style: GoogleFonts.cairo(fontSize: 16, fontWeight: FontWeight.bold)),
        content: TextField(
          controller: newPinCtrl,
          keyboardType: TextInputType.number,
          maxLength: 4,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 20, letterSpacing: 8),
          decoration: InputDecoration(
            hintText: 'أدخل 4 أرقام جديدة',
            filled: true,
            fillColor: const Color(0xFF04070E),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('إلغاء', style: GoogleFonts.cairo(color: Colors.grey))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: _accentColor, foregroundColor: Colors.black),
            onPressed: () {
              if (newPinCtrl.text.length == 4) {
                setState(() => _vaultPin = newPinCtrl.text);
                _saveDownloadsToDisk();
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('تم تحديث رمز الخزنة بنجاح', style: GoogleFonts.cairo())),
                );
              }
            },
            child: Text('حفظ الرمز', style: GoogleFonts.cairo(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  void _navigateToUrl(String input) {
    String target = input.trim();
    if (target.isEmpty) return;
    if (!target.startsWith('http://') && !target.startsWith('https://')) {
      if (target.contains('.') && !target.contains(' ')) {
        target = 'https://$target';
      } else {
        target = 'https://www.google.com/search?q=${Uri.encodeComponent(target)}';
      }
    }
    setState(() {
      _activeTab.isHome = false;
      _activeTab.url = target;
      _urlController.text = target;
    });
    _activeTab.controller?.loadUrl(urlRequest: URLRequest(url: WebUri(target)));
    _urlFocusNode.unfocus();
  }

  void _addNewTab({bool isIncognito = false}) {
    setState(() {
      _tabs.add(BrowserTabModel(
        id: 'tab_${DateTime.now().millisecondsSinceEpoch}',
        isIncognito: isIncognito,
        title: isIncognito ? 'تبويب خفي' : 'الرئيسية',
      ));
      _activeTabIndex = _tabs.length - 1;
      _urlController.clear();
    });
  }

  void _showTabsSwitcherSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF0D1322),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('التبويبات (${_tabs.length})', style: GoogleFonts.cairo(fontSize: 16, fontWeight: FontWeight.bold)),
                Row(
                  children: [
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.deepPurpleAccent, foregroundColor: Colors.white),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _addNewTab(isIncognito: true);
                      },
                      icon: const Icon(Icons.privacy_tip_rounded, size: 16),
                      label: Text('تبويب خفي', style: GoogleFonts.cairo(fontWeight: FontWeight.bold, fontSize: 11)),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: _accentColor, foregroundColor: Colors.black),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _addNewTab(isIncognito: false);
                      },
                      icon: const Icon(Icons.add, size: 16),
                      label: Text('جديد', style: GoogleFonts.cairo(fontWeight: FontWeight.bold, fontSize: 11)),
                    ),
                  ],
                ),
              ],
            ),
            const Divider(color: Colors.white12),
            SizedBox(
              height: 220,
              child: ListView.builder(
                itemCount: _tabs.length,
                itemBuilder: (context, index) {
                  var tab = _tabs[index];
                  bool isCurrent = index == _activeTabIndex;
                  return ListTile(
                    selected: isCurrent,
                    selectedTileColor: _accentColor.withOpacity(0.1),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    leading: Icon(
                      tab.isIncognito ? Icons.privacy_tip_rounded : (tab.isHome ? Icons.home_rounded : Icons.public_rounded),
                      color: tab.isIncognito ? Colors.purpleAccent : (isCurrent ? _accentColor : Colors.grey),
                    ),
                    title: Text(tab.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: GoogleFonts.cairo(fontSize: 13, fontWeight: FontWeight.bold)),
                    subtitle: Text(tab.isHome ? (tab.isIncognito ? 'تصفح خفي لا يحفظ السجل' : 'الصفحة الرئيسية') : tab.url, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Colors.grey)),
                    trailing: _tabs.length > 1
                        ? IconButton(
                            icon: const Icon(Icons.close, size: 18, color: Colors.redAccent),
                            onPressed: () async {
                              if (tab.isIncognito) {
                                await InAppWebViewController.clearAllCache();
                              }
                              Navigator.pop(ctx);
                              setState(() {
                                _tabs.removeAt(index);
                                if (_activeTabIndex >= _tabs.length) _activeTabIndex = _tabs.length - 1;
                                _urlController.text = _activeTab.isHome ? '' : _activeTab.url;
                              });
                            },
                          )
                        : null,
                    onTap: () {
                      Navigator.pop(ctx);
                      setState(() {
                        _activeTabIndex = index;
                        _urlController.text = _activeTab.isHome ? '' : _activeTab.url;
                      });
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showBrowserToolsMenu() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF0D1322),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('أدوات المتصفح المتقدمة', style: GoogleFonts.cairo(fontSize: 16, fontWeight: FontWeight.bold)),
            const Divider(color: Colors.white12),
            SwitchListTile(
              activeColor: _accentColor,
              secondary: const Icon(Icons.desktop_windows_rounded),
              title: Text('وضع موقع سطح المكتب (Desktop Mode)', style: GoogleFonts.cairo(fontSize: 13, fontWeight: FontWeight.bold)),
              value: _isDesktopMode,
              onChanged: (val) {
                Navigator.pop(ctx);
                setState(() => _isDesktopMode = val);
                _activeTab.controller?.setSettings(
                  settings: InAppWebViewSettings(
                    userAgent: _currentUserAgent,
                    preferredContentMode: _isDesktopMode ? UserPreferredContentMode.DESKTOP : UserPreferredContentMode.MOBILE,
                  ),
                );
                _activeTab.controller?.reload();
              },
            ),
            SwitchListTile(
              activeColor: _accentColor,
              secondary: const Icon(Icons.dark_mode_rounded),
              title: Text('فرض الوضع الليلي على المواقع (Force Dark)', style: GoogleFonts.cairo(fontSize: 13, fontWeight: FontWeight.bold)),
              value: _forceWebDarkMode,
              onChanged: (val) {
                Navigator.pop(ctx);
                setState(() => _forceWebDarkMode = val);
                _activeTab.controller?.setSettings(
                  settings: InAppWebViewSettings(
                    userAgent: _currentUserAgent,
                    forceDark: _forceWebDarkMode ? ForceDark.ON : ForceDark.OFF,
                  ),
                );
              },
            ),
            SwitchListTile(
              activeColor: _accentColor,
              secondary: const Icon(Icons.hide_image_outlined),
              title: Text('حظر الصور لتوفير الباقة (No-Images Mode)', style: GoogleFonts.cairo(fontSize: 13, fontWeight: FontWeight.bold)),
              value: _blockImagesMode,
              onChanged: (val) {
                Navigator.pop(ctx);
                setState(() => _blockImagesMode = val);
                _activeTab.controller?.setSettings(
                  settings: InAppWebViewSettings(
                    userAgent: _currentUserAgent,
                    blockNetworkImage: _blockImagesMode,
                  ),
                );
                _activeTab.controller?.reload();
              },
            ),
            ListTile(
              leading: Icon(Icons.find_in_page_rounded, color: _accentColor),
              title: Text('البحث عن كلمة داخل الصفحة (Find in Page)', style: GoogleFonts.cairo(fontSize: 13, fontWeight: FontWeight.bold)),
              onTap: () {
                Navigator.pop(ctx);
                setState(() => _showFindInPage = true);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showDetectedMediaSheet() {
    _scanPageForVideos();
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF0D1322),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            int selectedCount = detectedMediaList.where((m) => m.isSelectedForBatch).length;
            return DraggableScrollableSheet(
              initialChildSize: 0.6,
              minChildSize: 0.4,
              maxChildSize: 0.9,
              expand: false,
              builder: (_, scrollController) {
                return Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    children: [
                      Container(width: 42, height: 4, decoration: BoxDecoration(color: Colors.grey[600], borderRadius: BorderRadius.circular(10))),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.radar_rounded, color: _accentColor),
                              const SizedBox(width: 8),
                              Text('الوسائط المكتشفة (${detectedMediaList.length})', style: GoogleFonts.cairo(fontSize: 16, fontWeight: FontWeight.bold)),
                            ],
                          ),
                          Row(
                            children: [
                              if (selectedCount > 0)
                                ElevatedButton(
                                  style: ElevatedButton.styleFrom(backgroundColor: Colors.greenAccent, foregroundColor: Colors.black, padding: const EdgeInsets.symmetric(horizontal: 10)),
                                  onPressed: () {
                                    Navigator.pop(context);
                                    for (var m in detectedMediaList.where((item) => item.isSelectedForBatch)) {
                                      _enqueueOrStartDownload(url: m.url, referer: m.referer, cookies: '', fileName: m.title, isHls: m.isHls);
                                    }
                                    setState(() => _selectedIndex = 1);
                                  },
                                  child: Text('تحميل المحدد ($selectedCount)', style: GoogleFonts.cairo(fontSize: 11, fontWeight: FontWeight.bold)),
                                ),
                              TextButton(
                                onPressed: () {
                                  setState(() => detectedMediaList.clear());
                                  Navigator.pop(context);
                                },
                                child: Text('مسح', style: GoogleFonts.cairo(color: Colors.redAccent)),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const Divider(color: Colors.white12),
                      if (detectedMediaList.isEmpty)
                        Expanded(
                          child: Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.smart_display_outlined, size: 56, color: Colors.grey[600]),
                                const SizedBox(height: 12),
                                Text('لا توجد وسائط ملتقطة بعد', style: GoogleFonts.cairo(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.grey[400])),
                                const SizedBox(height: 4),
                                Text('شغّل الفيديو داخل الصفحة وسيتم تسميته والتقاطه تلقائياً', textAlign: TextAlign.center, style: GoogleFonts.cairo(fontSize: 12, color: Colors.grey[500])),
                              ],
                            ),
                          ),
                        )
                      else
                        Expanded(
                          child: ListView.builder(
                            physics: const BouncingScrollPhysics(),
                            controller: scrollController,
                            itemCount: detectedMediaList.length,
                            itemBuilder: (context, index) {
                              var media = detectedMediaList[index];
                              Color itemColor = _getMediaColor(media.title, isSubtitle: media.isSubtitle);
                              IconData itemIcon = _getMediaIcon(media.title, isSubtitle: media.isSubtitle);

                              return Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF04070E),
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: itemColor.withOpacity(0.35)),
                                ),
                                child: ListTile(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                  leading: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Checkbox(
                                        activeColor: _accentColor,
                                        value: media.isSelectedForBatch,
                                        onChanged: (val) => setSheetState(() => media.isSelectedForBatch = val ?? false),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.all(8),
                                        decoration: BoxDecoration(
                                          color: itemColor.withOpacity(0.15),
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                        child: Icon(itemIcon, color: itemColor, size: 22),
                                      ),
                                    ],
                                  ),
                                  title: Text(media.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: GoogleFonts.cairo(fontWeight: FontWeight.bold, fontSize: 13)),
                                  subtitle: Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                          decoration: BoxDecoration(color: itemColor.withOpacity(0.15), borderRadius: BorderRadius.circular(6)),
                                          child: Text(media.sizeText, style: GoogleFonts.cairo(fontSize: 10, color: itemColor, fontWeight: FontWeight.bold)),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(child: Text(media.type, style: GoogleFonts.cairo(fontSize: 11, color: Colors.grey[400]), overflow: TextOverflow.ellipsis)),
                                      ],
                                    ),
                                  ),
                                  trailing: ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: _accentColor,
                                      foregroundColor: Colors.black,
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                    onPressed: () {
                                      Navigator.pop(context);
                                      _showPreDownloadDialog(media.url, suggestedName: media.title, customReferer: media.referer);
                                    },
                                    child: Text('تحميل', style: GoogleFonts.cairo(fontWeight: FontWeight.bold, fontSize: 12)),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  Future<bool> _handleBackNavigation() async {
    if (_showFindInPage) {
      setState(() => _showFindInPage = false);
      _activeTab.controller?.clearMatches();
      return false;
    }
    if (_selectedIndex != 0) {
      setState(() => _selectedIndex = 0);
      return false;
    }
    if (!_activeTab.isHome && _activeTab.controller != null && await _activeTab.controller!.canGoBack()) {
      await _activeTab.controller!.goBack();
      return false;
    }
    if (!_activeTab.isHome) {
      setState(() {
        _activeTab.isHome = true;
        _activeTab.title = _activeTab.isIncognito ? 'تبويب خفي' : 'الرئيسية';
        _urlController.clear();
        detectedMediaList.clear();
      });
      return false;
    }
    if (!mounted) return true;
    bool? exitApp = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0D1322),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text('إغلاق التطبيق', style: GoogleFonts.cairo(fontWeight: FontWeight.bold, fontSize: 16)),
        content: Text('ملاحظة: إذا كان هناك تحميل نشط، اضغط على زر Home في هاتفك لإبقائه يعمل في الخلفية بأقصى سرعة.', style: GoogleFonts.cairo(fontSize: 13)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('بقاء', style: GoogleFonts.cairo(color: Colors.grey))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: _accentColor, foregroundColor: Colors.black),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('خروج', style: GoogleFonts.cairo(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    return exitApp ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final Color bgColor = _amoledDark ? const Color(0xFF03050A) : const Color(0xFF080D19);
    final Color cardColor = _activeTab.isIncognito
        ? const Color(0xFF1A102E)
        : (_amoledDark ? const Color(0xFF0D1322) : const Color(0xFF131B2E));

    int savedDataBytes = _blockedAdsCount * 184320;
    DownloadTaskModel? activeDownload;
    try {
      activeDownload = downloadsList.firstWhere((d) => d.status == 'downloading');
    } catch (_) {}

    List<DownloadTaskModel> filteredDownloads = downloadsList.where((d) {
      if (_selectedCategory == 'vault') {
        if (!d.isPrivate || !_vaultUnlocked) return false;
      } else {
        if (d.isPrivate) return false;
        if (_selectedCategory != 'all' && d.category != _selectedCategory) return false;
      }
      if (_searchQuery.isNotEmpty) {
        return d.fileName.toLowerCase().contains(_searchQuery.toLowerCase()) ||
            d.sourceDomain.toLowerCase().contains(_searchQuery.toLowerCase());
      }
      return true;
    }).toList();

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        bool shouldExit = await _handleBackNavigation();
        if (shouldExit && context.mounted) {
          SystemNavigator.pop();
        }
      },
      child: Scaffold(
        backgroundColor: bgColor,
        body: SafeArea(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: IndexedStack(
              key: ValueKey<int>(_selectedIndex),
              index: _selectedIndex,
              children: [
                // 1. شاشة المتصفح الخالي من الإعلانات
                Column(
                  children: [
                    Container(
                      height: 62,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                      decoration: BoxDecoration(
                        color: cardColor,
                        border: const Border(bottom: BorderSide(color: Colors.white10, width: 0.8)),
                      ),
                      child: Row(
                        children: [
                          InkWell(
                            onTap: _showTabsSwitcherSheet,
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
                              decoration: BoxDecoration(color: bgColor, borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.white24)),
                              child: Text('${_tabs.length}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: _accentColor)),
                            ),
                          ),
                          const SizedBox(width: 5),
                          InkWell(
                            onTap: _showBrowserToolsMenu,
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(color: bgColor, borderRadius: BorderRadius.circular(10)),
                              child: Icon(Icons.tune_rounded, size: 18, color: _accentColor),
                            ),
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Container(
                              height: 44,
                              decoration: BoxDecoration(
                                color: bgColor,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: _activeTab.isIncognito ? Colors.purpleAccent : Colors.white12),
                              ),
                              child: TextField(
                                controller: _urlController,
                                focusNode: _urlFocusNode,
                                textDirection: TextDirection.ltr,
                                style: const TextStyle(fontSize: 13, color: Colors.white),
                                onTap: () {
                                  _urlController.selection = TextSelection(baseOffset: 0, extentOffset: _urlController.text.length);
                                },
                                decoration: InputDecoration(
                                  hintText: _activeTab.isIncognito ? 'تصفح خفي بدون إعلانات...' : 'ابحث أو اكتب رابط الموقع...',
                                  hintStyle: GoogleFonts.cairo(color: Colors.grey[500], fontSize: 12),
                                  border: InputBorder.none,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                  suffixIcon: !_activeTab.isHome
                                      ? IconButton(
                                          padding: EdgeInsets.zero,
                                          icon: const Icon(Icons.refresh_rounded, color: Colors.grey, size: 18),
                                          onPressed: () => _activeTab.controller?.reload(),
                                        )
                                      : Icon(Icons.search_rounded, color: _accentColor, size: 19),
                                ),
                                onSubmitted: _navigateToUrl,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          InkWell(
                            onTap: _showDetectedMediaSheet,
                            borderRadius: BorderRadius.circular(14),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 250),
                              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
                              decoration: BoxDecoration(
                                color: detectedMediaList.isNotEmpty ? _accentColor : bgColor,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: _accentColor.withOpacity(0.5)),
                              ),
                              child: Row(
                                children: [
                                  Icon(Icons.download_rounded, size: 20, color: detectedMediaList.isNotEmpty ? Colors.black : _accentColor),
                                  if (detectedMediaList.isNotEmpty) ...[
                                    const SizedBox(width: 4),
                                    Text('${detectedMediaList.length}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.black)),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    if (_showFindInPage)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        color: cardColor,
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _findInPageCtrl,
                                autofocus: true,
                                style: const TextStyle(fontSize: 13),
                                onChanged: (val) => _activeTab.controller?.findAllAsync(find: val),
                                decoration: InputDecoration(
                                  hintText: 'ابحث عن نص داخل الصفحة...',
                                  hintStyle: GoogleFonts.cairo(fontSize: 12),
                                  isDense: true,
                                  border: InputBorder.none,
                                ),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.keyboard_arrow_up_rounded),
                              onPressed: () => _activeTab.controller?.findNext(forward: false),
                            ),
                            IconButton(
                              icon: const Icon(Icons.keyboard_arrow_down_rounded),
                              onPressed: () => _activeTab.controller?.findNext(forward: true),
                            ),
                            IconButton(
                              icon: const Icon(Icons.close, color: Colors.redAccent),
                              onPressed: () {
                                _activeTab.controller?.clearMatches();
                                setState(() => _showFindInPage = false);
                              },
                            ),
                          ],
                        ),
                      ),

                    if (activeDownload != null)
                      InkWell(
                        onTap: () => setState(() => _selectedIndex = 1),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                          color: _accentColor.withOpacity(0.15),
                          child: Row(
                            children: [
                              Icon(Icons.downloading_rounded, size: 16, color: _accentColor),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'جاري تحميل: ${activeDownload.fileName}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.cairo(fontSize: 11, fontWeight: FontWeight.bold),
                                ),
                              ),
                              Text(
                                '${(activeDownload.progress * 100).toStringAsFixed(0)}% • ${formatBytes(activeDownload.speedBytesPerSec.toInt())}/ث',
                                style: GoogleFonts.cairo(fontSize: 11, fontWeight: FontWeight.bold, color: _accentColor),
                              ),
                            ],
                          ),
                        ),
                      ),

                    if (!_activeTab.isHome && webProgress < 1.0)
                      LinearProgressIndicator(value: webProgress, minHeight: 2.5, color: _accentColor, backgroundColor: Colors.transparent),

                    Expanded(
                      child: Stack(
                        children: [
                          IndexedStack(
                            index: _activeTabIndex,
                            children: _tabs.map((tab) {
                              return InAppWebView(
                                key: tab.webViewKey,
                                initialUrlRequest: URLRequest(url: WebUri(tab.url)),
                                initialUserScripts: UnmodifiableListView([
                                  UserScript(
                                    source: _deepSnifferAndZeroAdScript,
                                    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
                                    forMainFrameOnly: false,
                                  ),
                                ]),
                                initialSettings: InAppWebViewSettings(
                                  javaScriptEnabled: true,
                                  useOnDownloadStart: true,
                                  useShouldInterceptRequest: true,
                                  useShouldOverrideUrlLoading: true,
                                  mediaPlaybackRequiresUserGesture: false,
                                  userAgent: _currentUserAgent,
                                  incognito: tab.isIncognito,
                                  blockNetworkImage: _blockImagesMode,
                                  allowsInlineMediaPlayback: true,
                                  thirdPartyCookiesEnabled: !tab.isIncognito,
                                  supportMultipleWindows: true,
                                  javaScriptCanOpenWindowsAutomatically: false,
                                  mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
                                ),
                                onWebViewCreated: (controller) {
                                  tab.controller = controller;
                                  controller.addJavaScriptHandler(
                                    handlerName: 'onMediaDetected',
                                    callback: (args) {
                                      if (args.isNotEmpty && tab == _activeTab) {
                                        String url = args[0].toString();
                                        String tag = args.length > 1 ? args[1].toString() : 'Sniffer';
                                        String frameUrl = args.length > 2 ? args[2].toString() : tab.url;
                                        String pTitle = args.length > 3 ? args[3].toString() : tab.title;
                                        String extra = args.length > 4 ? args[4].toString() : '';
                                        _registerDetectedUrl(url, sourceTag: tag, customReferer: frameUrl, pageTitle: pTitle, extra: extra);
                                      }
                                    },
                                  );
                                },
                                onCreateWindow: (controller, createWindowAction) async {
                                  // نمنع أي نافذة جديدة. رابط من نفس الموقع يُفتح في نفس التبويب،
                                  // وأي موقع آخر يُمنع مع زر "فتح" يدوي، والإعلانات تُمنع بصمت
                                  final String? newUrl = createWindowAction.request.url?.toString();
                                  if (newUrl != null && newUrl.startsWith('http') && !_isAdUrl(newUrl)) {
                                    if (_isSameHost(newUrl, tab.url)) {
                                      controller.loadUrl(urlRequest: URLRequest(url: WebUri(newUrl)));
                                    } else {
                                      setState(() => _blockedAdsCount++);
                                      _notifyPopupBlocked(controller, newUrl);
                                    }
                                  } else {
                                    setState(() => _blockedAdsCount++);
                                  }
                                  return false;
                                },
                                shouldOverrideUrlLoading: (controller, navigationAction) async {
                                  String targetUrl = navigationAction.request.url.toString();
                                  if (targetUrl.startsWith('magnet:')) {
                                    _openTorrentSource(targetUrl);
                                    return NavigationActionPolicy.CANCEL;
                                  }
                                  if (_adBlockEnabled && _isAdUrl(targetUrl)) {
                                    setState(() => _blockedAdsCount++);
                                    return NavigationActionPolicy.CANCEL;
                                  }
                                  return NavigationActionPolicy.ALLOW;
                                },
                                onTitleChanged: (controller, title) {
                                  if (title != null && title.isNotEmpty) {
                                    setState(() => tab.title = title);
                                  }
                                },
                                onLoadStart: (controller, url) {
                                  String u = url.toString();
                                  if (u == 'about:blank') return;
                                  setState(() {
                                    tab.isHome = false;
                                    tab.url = u;
                                    if (tab == _activeTab && !_urlFocusNode.hasFocus) _urlController.text = u;
                                    if (tab == _activeTab) detectedMediaList.clear();
                                  });
                                },
                                onLoadStop: (controller, url) => _scanPageForVideos(),
                                onProgressChanged: (controller, progress) {
                                  if (tab == _activeTab) setState(() => webProgress = progress / 100);
                                },
                                onDownloadStartRequest: (controller, request) {
                                  String dlUrl = request.url.toString();
                                  String fName = request.suggestedFilename ?? '';
                                  final String dlLower = dlUrl.toLowerCase().split('?').first;
                                  if (dlLower.endsWith('.torrent') || fName.toLowerCase().endsWith('.torrent')) {
                                    _openTorrentFromUrl(dlUrl, tab.url);
                                    return;
                                  }
                                  _showPreDownloadDialog(
                                    dlUrl,
                                    suggestedName: fName.isNotEmpty ? fName : null,
                                    customReferer: tab.url,
                                  );
                                },
                                shouldInterceptRequest: (controller, request) async {
                                  String url = request.url.toString();
                                  String lower = url.toLowerCase();

                                  if (_adBlockEnabled && _isAdUrl(lower)) {
                                    WidgetsBinding.instance.addPostFrameCallback((_) {
                                      if (mounted) setState(() => _blockedAdsCount++);
                                    });
                                    return WebResourceResponse(data: Uint8List(0), statusCode: 204);
                                  }

                                  String accept = (request.headers?['Accept'] ?? '').toLowerCase();
                                  bool isMedia = lower.contains('.mp4') ||
                                      lower.contains('.m3u8') ||
                                      lower.contains('.mpd') ||
                                      lower.contains('.mkv') ||
                                      lower.contains('.webm') ||
                                      lower.contains('.mp3') ||
                                      lower.contains('.m4a') ||
                                      lower.contains('.vtt') ||
                                      lower.contains('.srt') ||
                                      lower.contains('.apk') ||
                                      lower.contains('.zip') ||
                                      lower.contains('.rar') ||
                                      lower.contains('.pdf') ||
                                      lower.contains('mime=video') ||
                                      lower.contains('/manifest') ||
                                      accept.contains('video/');

                                  if (isMedia && tab == _activeTab) {
                                    String reqReferer = request.headers?['Referer'] ?? tab.url;
                                    WidgetsBinding.instance.addPostFrameCallback((_) {
                                      _registerDetectedUrl(url, sourceTag: 'شبكة ذكية', customReferer: reqReferer, pageTitle: tab.title);
                                    });
                                  }
                                  return null;
                                },
                              );
                            }).toList(),
                          ),

                          if (_activeTab.isHome)
                            Container(
                              color: bgColor,
                              child: SingleChildScrollView(
                                physics: const BouncingScrollPhysics(),
                                padding: const EdgeInsets.all(18),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.all(20),
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          colors: [const Color(0xFF0A192F), _accentColor.withOpacity(0.25), const Color(0xFF09203F)],
                                          begin: Alignment.topRight,
                                          end: Alignment.bottomLeft,
                                        ),
                                        borderRadius: BorderRadius.circular(24),
                                        border: Border.all(color: _accentColor.withOpacity(0.45)),
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Container(
                                                padding: const EdgeInsets.all(11),
                                                decoration: BoxDecoration(
                                                  color: _accentColor,
                                                  borderRadius: BorderRadius.circular(14),
                                                ),
                                                child: const Icon(Icons.bolt_rounded, color: Colors.black, size: 26),
                                              ),
                                              const SizedBox(width: 12),
                                              Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text('Drop Download Pro', style: GoogleFonts.cairo(fontSize: 19, fontWeight: FontWeight.bold, color: Colors.white)),
                                                  Text('تصفح نظيف 100% بدون إعلانات + تسريع متوازي', style: GoogleFonts.cairo(fontSize: 11, color: _accentColor)),
                                                ],
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 18),
                                          Row(
                                            mainAxisAlignment: MainAxisAlignment.spaceAround,
                                            children: [
                                              _statBadge(Icons.cloud_download_rounded, formatBytes(_totalDownloadedMonthBytes), 'تم تحميله'),
                                              _statBadge(Icons.shield_rounded, formatBytes(savedDataBytes), 'بيانات موفرة'),
                                              _statBadge(Icons.speed_rounded, '${_threadsCount}x', 'مسارات السرعة'),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 22),
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text('المفضلة والوصول السريع', style: GoogleFonts.cairo(fontSize: 15, fontWeight: FontWeight.bold)),
                                        Row(
                                          children: [
                                            TextButton.icon(
                                              onPressed: _showBatchUrlImportDialog,
                                              icon: Icon(Icons.playlist_add_rounded, size: 18, color: _accentColor),
                                              label: Text('استيراد روابط', style: GoogleFonts.cairo(fontSize: 11, color: _accentColor)),
                                            ),
                                            IconButton(
                                              icon: Icon(Icons.add_circle_outline_rounded, color: _accentColor, size: 20),
                                              onPressed: _showAddBookmarkDialog,
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    GridView.builder(
                                      shrinkWrap: true,
                                      physics: const NeverScrollableScrollPhysics(),
                                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: 4,
                                        mainAxisSpacing: 12,
                                        crossAxisSpacing: 12,
                                      ),
                                      itemCount: _bookmarks.length,
                                      itemBuilder: (context, idx) {
                                        var bm = _bookmarks[idx];
                                        return InkWell(
                                          onTap: () => _navigateToUrl(bm['url'] ?? ''),
                                          onLongPress: () {
                                            setState(() => _bookmarks.removeAt(idx));
                                            _saveDownloadsToDisk();
                                          },
                                          borderRadius: BorderRadius.circular(16),
                                          child: Container(
                                            decoration: BoxDecoration(
                                              color: cardColor,
                                              borderRadius: BorderRadius.circular(16),
                                              border: Border.all(color: Colors.white10),
                                            ),
                                            child: Column(
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              children: [
                                                Container(
                                                  padding: const EdgeInsets.all(10),
                                                  decoration: BoxDecoration(color: _accentColor.withOpacity(0.15), shape: BoxShape.circle),
                                                  child: Icon(Icons.language_rounded, color: _accentColor, size: 22),
                                                ),
                                                const SizedBox(height: 6),
                                                Text(bm['title'] ?? 'موقع', maxLines: 1, overflow: TextOverflow.ellipsis, style: GoogleFonts.cairo(fontSize: 11, fontWeight: FontWeight.bold)),
                                              ],
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                    const SizedBox(height: 22),
                                    InkWell(
                                      onTap: _toggleLocalWifiServer,
                                      borderRadius: BorderRadius.circular(18),
                                      child: Container(
                                        padding: const EdgeInsets.all(16),
                                        decoration: BoxDecoration(
                                          color: cardColor,
                                          borderRadius: BorderRadius.circular(18),
                                          border: Border.all(color: _localServerAddress != null ? Colors.greenAccent : Colors.white10),
                                        ),
                                        child: Row(
                                          children: [
                                            Container(
                                              padding: const EdgeInsets.all(10),
                                              decoration: BoxDecoration(
                                                color: (_localServerAddress != null ? Colors.greenAccent : _accentColor).withOpacity(0.15),
                                                borderRadius: BorderRadius.circular(12),
                                              ),
                                              child: Icon(Icons.wifi_tethering_rounded, color: _localServerAddress != null ? Colors.greenAccent : _accentColor),
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    _localServerAddress != null ? 'سيرفر النقل اللاسلكي نشط' : 'نقل الملفات للكمبيوتر عبر الواي فاي',
                                                    style: GoogleFonts.cairo(fontSize: 13, fontWeight: FontWeight.bold),
                                                  ),
                                                  Text(
                                                    _localServerAddress != null ? 'افتح الرابط على الكمبيوتر: $_localServerAddress' : 'اضغط لتشغيل مشاركة الملفات بدون كابل USB',
                                                    style: GoogleFonts.cairo(fontSize: 11, color: _localServerAddress != null ? Colors.greenAccent : Colors.grey[400]),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            Icon(_localServerAddress != null ? Icons.stop_circle_outlined : Icons.arrow_forward_ios_rounded, size: 18, color: Colors.grey),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),

                // 2. شاشة مدير التحميلات والملفات الذكي
                Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                      color: cardColor,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('مدير الملفات والوسائط', style: GoogleFonts.cairo(fontSize: 18, fontWeight: FontWeight.bold)),
                              Row(
                                children: [
                                  IconButton(
                                    icon: Icon(_compactView ? Icons.view_agenda_rounded : Icons.view_headline_rounded, color: _accentColor, size: 22),
                                    tooltip: 'تبديل العرض المضغوط / الواسع',
                                    onPressed: () => setState(() => _compactView = !_compactView),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.drive_file_rename_outline_rounded, color: Colors.purpleAccent, size: 22),
                                    tooltip: 'إعادة التسمية الجماعية',
                                    onPressed: _showBatchRenameDialog,
                                  ),
                                  IconButton(
                                    icon: Icon(_groupBySeries ? Icons.folder_special : Icons.view_list_rounded, color: _accentColor, size: 22),
                                    tooltip: 'تجميع السلاسل تلقائياً',
                                    onPressed: () => setState(() => _groupBySeries = !_groupBySeries),
                                  ),
                                  IconButton(
                                    icon: Icon(_vaultUnlocked ? Icons.lock_open_rounded : Icons.lock_outline_rounded, color: _vaultUnlocked ? Colors.amber : Colors.grey, size: 22),
                                    tooltip: 'الخزنة الخاصة (PIN)',
                                    onPressed: _promptVaultPin,
                                  ),
                                ],
                              ),
                            ],
                          ),
                          Container(
                            height: 38,
                            margin: const EdgeInsets.only(bottom: 10),
                            decoration: BoxDecoration(
                              color: bgColor,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: Colors.white10),
                            ),
                            child: TextField(
                              controller: _searchDownloadsCtrl,
                              style: const TextStyle(fontSize: 12),
                              onChanged: (val) => setState(() => _searchQuery = val.trim()),
                              decoration: InputDecoration(
                                hintText: 'ابحث بالاسم أو الموقع المصدر...',
                                hintStyle: GoogleFonts.cairo(fontSize: 11, color: Colors.grey[500]),
                                prefixIcon: const Icon(Icons.search_rounded, size: 17, color: Colors.grey),
                                border: InputBorder.none,
                                contentPadding: const EdgeInsets.symmetric(vertical: 8),
                              ),
                            ),
                          ),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            physics: const BouncingScrollPhysics(),
                            child: Row(
                              children: [
                                _categoryChip('all', 'الكل', Icons.folder_copy_rounded, bgColor),
                                _categoryChip('video', 'فيديوهات', Icons.movie_filter_rounded, bgColor),
                                _categoryChip('audio', 'صوتيات', Icons.audiotrack_rounded, bgColor),
                                _categoryChip('app', 'تطبيقات', Icons.android_rounded, bgColor),
                                _categoryChip('doc', 'مستندات وترجمة', Icons.subtitles_rounded, bgColor),
                                if (_vaultUnlocked) _categoryChip('vault', 'الخزنة الخاصة', Icons.shield_rounded, bgColor),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: filteredDownloads.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(24),
                                    decoration: BoxDecoration(color: cardColor, shape: BoxShape.circle),
                                    child: Icon(Icons.downloading_rounded, size: 56, color: _accentColor),
                                  ),
                                  const SizedBox(height: 14),
                                  Text('لا توجد ملفات في هذا القسم', style: GoogleFonts.cairo(fontSize: 16, fontWeight: FontWeight.bold)),
                                  const SizedBox(height: 4),
                                  Text('تصفح المواقع وشغّل الفيديو لالتقاطه وتحميله بأقصى سرعة', style: GoogleFonts.cairo(fontSize: 12, color: Colors.grey[400])),
                                ],
                              ),
                            )
                          : ListView.builder(
                              physics: const BouncingScrollPhysics(),
                              padding: const EdgeInsets.all(14),
                              itemCount: filteredDownloads.length,
                              itemBuilder: (context, index) {
                                var task = filteredDownloads[index];
                                bool isDone = task.status == 'completed';
                                bool isPaused = task.status == 'paused';
                                bool isQueued = task.status == 'queued';
                                bool isError = task.status == 'error';
                                Color taskColor = _getMediaColor(task.fileName);
                                IconData taskIcon = _getMediaIcon(task.fileName);

                                return Container(
                                  margin: EdgeInsets.only(bottom: _compactView ? 8 : 12),
                                  decoration: BoxDecoration(
                                    color: cardColor,
                                    borderRadius: BorderRadius.circular(_compactView ? 12 : 18),
                                    border: Border.all(
                                      color: isDone ? Colors.greenAccent.withOpacity(0.35) : taskColor.withOpacity(0.4),
                                    ),
                                  ),
                                  child: Column(
                                    children: [
                                      Padding(
                                        padding: EdgeInsets.all(_compactView ? 10 : 14),
                                        child: Row(
                                          children: [
                                            Container(
                                              width: _compactView ? 38 : 50,
                                              height: _compactView ? 38 : 50,
                                              decoration: BoxDecoration(
                                                color: isDone ? Colors.greenAccent.withOpacity(0.18) : taskColor.withOpacity(0.18),
                                                borderRadius: BorderRadius.circular(_compactView ? 10 : 14),
                                                border: Border.all(color: isDone ? Colors.greenAccent : taskColor, width: 1.2),
                                              ),
                                              child: Icon(
                                                taskIcon,
                                                color: isDone ? Colors.greenAccent : taskColor,
                                                size: _compactView ? 20 : 26,
                                              ),
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(task.fileName, style: GoogleFonts.cairo(fontWeight: FontWeight.bold, fontSize: _compactView ? 12 : 14), maxLines: 1, overflow: TextOverflow.ellipsis),
                                                  const SizedBox(height: 3),
                                                  Row(
                                                    children: [
                                                      Container(
                                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                                        decoration: BoxDecoration(
                                                          color: Colors.white.withOpacity(0.07),
                                                          borderRadius: BorderRadius.circular(6),
                                                        ),
                                                        child: Text(
                                                          _groupBySeries ? task.seriesGroup : task.sourceDomain,
                                                          style: GoogleFonts.cairo(fontSize: 10, color: taskColor),
                                                        ),
                                                      ),
                                                      const SizedBox(width: 8),
                                                      Expanded(
                                                        child: Text(
                                                          isDone
                                                              ? 'مكتمل (${formatBytes(task.downloadedBytes)})'
                                                              : isQueued
                                                                  ? 'في طابور الانتظار'
                                                                  : isPaused
                                                                      ? 'متوقف مؤقتاً'
                                                                      : isError
                                                                          ? task.errorMessage
                                                                          : '${formatBytes(task.speedBytesPerSec.toInt())}/ث • ${task.etaText}',
                                                          style: GoogleFonts.cairo(
                                                            fontSize: 11,
                                                            color: isDone ? Colors.greenAccent : (isError ? Colors.amber : Colors.grey[300]),
                                                          ),
                                                          maxLines: 1,
                                                          overflow: TextOverflow.ellipsis,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ],
                                              ),
                                            ),
                                            if (isDone) ...[
                                              IconButton(
                                                icon: const Icon(Icons.play_arrow_rounded, color: Colors.greenAccent, size: 28),
                                                tooltip: 'تشغيل في المشغل الاحترافي',
                                                onPressed: () => task.category == 'video' ? _openInBuiltInPlayer(task) : OpenFilex.open(task.savePath),
                                              ),
                                              PopupMenuButton<String>(
                                                icon: const Icon(Icons.more_vert_rounded, color: Colors.grey, size: 20),
                                                onSelected: (val) {
                                                  if (val == 'audio') _extractAudioFromVideo(task);
                                                  if (val == 'hash') _showFileHashDialog(task);
                                                  if (val == 'share') Share.shareXFiles([XFile(task.savePath)]);
                                                  if (val == 'delete') _cancelAndDeleteDownload(task);
                                                },
                                                itemBuilder: (_) => [
                                                  if (task.category == 'video')
                                                    PopupMenuItem(value: 'audio', child: Text('استخراج صوت M4A', style: GoogleFonts.cairo(fontSize: 12))),
                                                  PopupMenuItem(value: 'hash', child: Text('فحص بصمة الملف (MD5/SHA)', style: GoogleFonts.cairo(fontSize: 12))),
                                                  PopupMenuItem(value: 'share', child: Text('مشاركة الملف', style: GoogleFonts.cairo(fontSize: 12))),
                                                  PopupMenuItem(value: 'delete', child: Text('حذف نهائي', style: GoogleFonts.cairo(fontSize: 12, color: Colors.redAccent))),
                                                ],
                                              ),
                                            ] else ...[
                                              IconButton(
                                                icon: Icon(isPaused || isError || isQueued ? Icons.play_arrow_rounded : Icons.pause_rounded, color: Colors.white, size: 26),
                                                onPressed: () {
                                                  if (isPaused || isError || isQueued) {
                                                    _enqueueOrStartDownload(
                                                      url: task.url,
                                                      referer: task.referer,
                                                      cookies: task.cookies,
                                                      fileName: task.fileName,
                                                      knownSize: task.totalBytes,
                                                      supportsRanges: true,
                                                      isHls: task.isHls,
                                                      existingTask: task,
                                                      forceStartNow: true,
                                                    );
                                                  } else {
                                                    _pauseDownload(task);
                                                  }
                                                },
                                              ),
                                              if (isError || isPaused)
                                                IconButton(
                                                  icon: const Icon(Icons.link_rounded, color: Colors.amber, size: 21),
                                                  tooltip: 'تحديث الرابط المنتهي',
                                                  onPressed: () => _showRefreshLinkDialog(task),
                                                ),
                                              IconButton(
                                                icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 21),
                                                onPressed: () => _cancelAndDeleteDownload(task),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                      if (!isDone)
                                        Container(
                                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                                          child: Column(
                                            children: [
                                              ClipRRect(
                                                borderRadius: BorderRadius.circular(8),
                                                child: LinearProgressIndicator(
                                                  value: (task.totalBytes > 0 || (task.isHls && task.totalSegments > 0)) ? task.progress : null,
                                                  minHeight: 7,
                                                  backgroundColor: bgColor,
                                                  color: isPaused ? Colors.amber : taskColor,
                                                ),
                                              ),
                                              const SizedBox(height: 6),
                                              Row(
                                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                children: [
                                                  Text(
                                                    task.isHls
                                                        ? 'المقاطع: ${task.completedSegments}/${task.totalSegments} (${formatBytes(task.downloadedBytes)})'
                                                        : '${formatBytes(task.downloadedBytes)} / ${formatBytes(task.totalBytes)}',
                                                    style: GoogleFonts.cairo(fontSize: 11, color: Colors.grey[400]),
                                                  ),
                                                  Text(
                                                    (task.totalBytes > 0 || task.totalSegments > 0)
                                                        ? '${(task.progress * 100).toStringAsFixed(1)}%'
                                                        : 'جاري التنزيل...',
                                                    style: GoogleFonts.cairo(fontSize: 11, fontWeight: FontWeight.bold, color: taskColor),
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ),
                                        ),
                                    ],
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),

                // 3. شاشة الإعدادات الشاملة
                ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text('إعدادات Drop Download Pro', style: GoogleFonts.cairo(fontSize: 20, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 16),

                    _settingsSectionTitle('المظهر والألوان (Dynamic Theme)'),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(18)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('اختر لون الهوية المفضل للتطبيق:', style: GoogleFonts.cairo(fontSize: 13, fontWeight: FontWeight.bold)),
                          const SizedBox(height: 12),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceAround,
                            children: List.generate(_accentColors.length, (idx) {
                              bool selected = _accentColorIndex == idx;
                              return GestureDetector(
                                onTap: () {
                                  setState(() => _accentColorIndex = idx);
                                  _saveDownloadsToDisk();
                                },
                                child: Container(
                                  width: 38,
                                  height: 38,
                                  decoration: BoxDecoration(
                                    color: _accentColors[idx],
                                    shape: BoxShape.circle,
                                    border: selected ? Border.all(color: Colors.white, width: 3) : null,
                                  ),
                                  child: selected ? const Icon(Icons.check, color: Colors.black, size: 20) : null,
                                ),
                              );
                            }),
                          ),
                          const Divider(color: Colors.white10, height: 24),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            activeColor: _accentColor,
                            title: Text('الوضع الليلي العميق (AMOLED Black)', style: GoogleFonts.cairo(fontSize: 13, fontWeight: FontWeight.bold)),
                            value: _amoledDark,
                            onChanged: (val) => setState(() => _amoledDark = val),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),

                    _settingsSectionTitle('تنظيم الملفات وإجراءات ما بعد التحميل'),
                    Container(
                      decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(18)),
                      child: Column(
                        children: [
                          SwitchListTile(
                            activeColor: _accentColor,
                            title: Text('التوجيه الذكي للمجلدات (Smart Routing)', style: GoogleFonts.cairo(fontSize: 13, fontWeight: FontWeight.bold)),
                            subtitle: Text('حفظ الفيديوهات في Movies والصوتيات في Music تلقائياً', style: GoogleFonts.cairo(fontSize: 11, color: Colors.grey[400])),
                            value: _smartFolderRouting,
                            onChanged: (val) => setState(() => _smartFolderRouting = val),
                          ),
                          const Divider(color: Colors.white10, height: 1),
                          SwitchListTile(
                            activeColor: _accentColor,
                            title: Text('اهتزاز التنبيه عند اكتمال التحميل', style: GoogleFonts.cairo(fontSize: 13, fontWeight: FontWeight.bold)),
                            value: _vibrateOnComplete,
                            onChanged: (val) => setState(() => _vibrateOnComplete = val),
                          ),
                          const Divider(color: Colors.white10, height: 1),
                          SwitchListTile(
                            activeColor: _accentColor,
                            title: Text('حذف المهمة من القائمة بعد الاكتمال', style: GoogleFonts.cairo(fontSize: 13, fontWeight: FontWeight.bold)),
                            value: _autoRemoveCompleted,
                            onChanged: (val) => setState(() => _autoRemoveCompleted = val),
                          ),
                          const Divider(color: Colors.white10, height: 1),
                          ListTile(
                            leading: Icon(Icons.password_rounded, color: _accentColor),
                            title: Text('تغيير رمز قفل الخزنة الخاصة (PIN)', style: GoogleFonts.cairo(fontSize: 13, fontWeight: FontWeight.bold)),
                            onTap: _showChangeVaultPinDialog,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),

                    _settingsSectionTitle('الجدولة وحماية الباقة'),
                    Container(
                      decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(18)),
                      child: Column(
                        children: [
                          SwitchListTile(
                            activeColor: _accentColor,
                            title: Text('التحميل عبر Wi-Fi فقط (حارس الباقة)', style: GoogleFonts.cairo(fontSize: 13, fontWeight: FontWeight.bold)),
                            value: _wifiOnlyMode,
                            onChanged: (val) => setState(() => _wifiOnlyMode = val),
                          ),
                          const Divider(color: Colors.white10, height: 1),
                          ListTile(
                            leading: Icon(Icons.play_circle_outline_rounded, color: _accentColor),
                            title: Text('جدولة ساعة بدء التحميل التلقائي', style: GoogleFonts.cairo(fontSize: 13, fontWeight: FontWeight.bold)),
                            subtitle: Text(
                              _scheduledStartTime == null ? 'غير مفعل' : 'الساعة ${_scheduledStartTime!.format(context)}',
                              style: GoogleFonts.cairo(fontSize: 11, color: Colors.grey[400]),
                            ),
                            onTap: () async {
                              TimeOfDay? picked = await showTimePicker(context: context, initialTime: TimeOfDay.now());
                              if (picked != null) setState(() => _scheduledStartTime = picked);
                            },
                          ),
                          const Divider(color: Colors.white10, height: 1),
                          ListTile(
                            leading: const Icon(Icons.stop_circle_outlined, color: Colors.amberAccent),
                            title: Text('جدولة ساعة إيقاف التحميل التلقائي', style: GoogleFonts.cairo(fontSize: 13, fontWeight: FontWeight.bold)),
                            subtitle: Text(
                              _scheduledStopTime == null ? 'غير مفعل' : 'الساعة ${_scheduledStopTime!.format(context)}',
                              style: GoogleFonts.cairo(fontSize: 11, color: Colors.grey[400]),
                            ),
                            onTap: () async {
                              TimeOfDay? picked = await showTimePicker(context: context, initialTime: TimeOfDay.now());
                              if (picked != null) setState(() => _scheduledStopTime = picked);
                            },
                          ),
                          const Divider(color: Colors.white10, height: 1),
                          ListTile(
                            leading: const Icon(Icons.battery_saver_rounded, color: Colors.greenAccent),
                            title: Text('استثناء التطبيق من تحسين البطارية', style: GoogleFonts.cairo(fontSize: 13, fontWeight: FontWeight.bold)),
                            onTap: () async {
                              try {
                                await nativeChannel.invokeMethod('requestIgnoreBattery');
                              } catch (_) {}
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),

                    _settingsSectionTitle('محرك التسريع المتوازي'),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(18)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('عدد مسارات الاتصال المتوازية:', style: GoogleFonts.cairo(fontWeight: FontWeight.bold, fontSize: 13)),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                decoration: BoxDecoration(color: _accentColor, borderRadius: BorderRadius.circular(8)),
                                child: Text('$_threadsCount مسارات', style: GoogleFonts.cairo(fontWeight: FontWeight.bold, color: Colors.black, fontSize: 12)),
                              ),
                            ],
                          ),
                          Slider(
                            value: _threadsCount.toDouble(),
                            min: 1,
                            max: 32,
                            divisions: 31,
                            activeColor: _accentColor,
                            onChanged: (val) => setState(() => _threadsCount = val.toInt()),
                          ),
                          const Divider(color: Colors.white10),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('سقف السرعة (Speed Limiter):', style: GoogleFonts.cairo(fontWeight: FontWeight.bold, fontSize: 13)),
                              Text(_speedLimitKBps == 0 ? 'غير محدود' : '$_speedLimitKBps KB/s', style: GoogleFonts.cairo(color: _accentColor, fontWeight: FontWeight.bold, fontSize: 12)),
                            ],
                          ),
                          Slider(
                            value: _speedLimitKBps.toDouble(),
                            min: 0,
                            max: 4096,
                            divisions: 8,
                            activeColor: _accentColor,
                            onChanged: (val) => setState(() => _speedLimitKBps = val.toInt()),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),

                    _settingsSectionTitle('النسخ الاحتياطي والذاكرة'),
                    Container(
                      decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(18)),
                      child: Column(
                        children: [
                          ListTile(
                            leading: Icon(Icons.backup_rounded, color: _accentColor),
                            title: Text('تصدير نسخة احتياطية للمفضلة والإعدادات', style: GoogleFonts.cairo(fontSize: 13, fontWeight: FontWeight.bold)),
                            onTap: () async {
                              String backupJson = jsonEncode({
                                'bookmarks': _bookmarks,
                                'accentColorIndex': _accentColorIndex,
                                'threadsCount': _threadsCount,
                              });
                              File backupFile = File('$_customSavePath/DropDownload_Backup.json');
                              await backupFile.writeAsString(backupJson);
                              Share.shareXFiles([XFile(backupFile.path)]);
                            },
                          ),
                          const Divider(color: Colors.white10, height: 1),
                          ListTile(
                            leading: const Icon(Icons.cleaning_services_rounded, color: Colors.amber),
                            title: Text('مسح الكاش وبيانات التصفح', style: GoogleFonts.cairo(fontSize: 13, fontWeight: FontWeight.bold)),
                            onTap: () async {
                              await InAppWebViewController.clearAllCache();
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('تم تنظيف ذاكرة المتصفح بنجاح', style: GoogleFonts.cairo())),
                                );
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                TorrentScreen(
                  accentColor: _accentColor,
                  savePath: '$_customSavePath/Torrents',
                  bgColor: bgColor,
                  cardColor: cardColor,
                ),
              ],
            ),
          ),
        ),
        bottomNavigationBar: Container(
          height: 66,
          decoration: BoxDecoration(
            color: cardColor,
            border: const Border(top: BorderSide(color: Colors.white10, width: 0.8)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _navBarItem(0, Icons.public_rounded, 'المتصفح'),
              if (_selectedIndex == 0 && !_activeTab.isHome) ...[
                IconButton(
                  icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 17, color: Colors.grey),
                  onPressed: () => _activeTab.controller?.goBack(),
                ),
                IconButton(
                  icon: const Icon(Icons.home_rounded, size: 21, color: Colors.grey),
                  onPressed: () {
                    setState(() {
                      _activeTab.isHome = true;
                      _activeTab.title = _activeTab.isIncognito ? 'تبويب خفي' : 'الرئيسية';
                      _urlController.clear();
                    });
                  },
                ),
              ],
              _navBarItem(1, Icons.downloading_rounded, 'التحميلات', badgeCount: downloadsList.where((d) => d.status == 'downloading').length),
              AnimatedBuilder(
                animation: TorrentManager.instance,
                builder: (BuildContext navCtx, Widget? navChild) => _navBarItem(
                  3,
                  Icons.hub_rounded,
                  'تورنت',
                  badgeCount: TorrentManager.instance.items.where((t) => t.isActive).length,
                ),
              ),
              _navBarItem(2, Icons.settings_rounded, 'الإعدادات'),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statBadge(IconData icon, String value, String label) {
    return Column(
      children: [
        Icon(icon, color: _accentColor, size: 20),
        const SizedBox(height: 4),
        Text(value, style: GoogleFonts.cairo(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white)),
        Text(label, style: GoogleFonts.cairo(fontSize: 10, color: Colors.grey[400])),
      ],
    );
  }

  Widget _navBarItem(int index, IconData icon, String label, {int badgeCount = 0}) {
    bool isSelected = _selectedIndex == index;
    return InkWell(
      onTap: () => setState(() => _selectedIndex = index),
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  decoration: BoxDecoration(
                    color: isSelected ? _accentColor.withOpacity(0.16) : Colors.transparent,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icon, size: 22, color: isSelected ? _accentColor : Colors.grey),
                ),
                if (badgeCount > 0)
                  Positioned(
                    right: -6,
                    top: -4,
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: const BoxDecoration(color: Colors.redAccent, shape: BoxShape.circle),
                      child: Text('$badgeCount', style: const TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Colors.white)),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: GoogleFonts.cairo(
                fontSize: 10,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                color: isSelected ? _accentColor : Colors.grey,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _categoryChip(String key, String label, IconData icon, Color bgColor) {
    bool isSelected = _selectedCategory == key;
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: ChoiceChip(
        selected: isSelected,
        onSelected: (_) => setState(() => _selectedCategory = key),
        backgroundColor: bgColor,
        selectedColor: _accentColor,
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: isSelected ? Colors.black : Colors.grey),
            const SizedBox(width: 4),
            Text(label, style: GoogleFonts.cairo(fontSize: 11, fontWeight: isSelected ? FontWeight.bold : FontWeight.normal, color: isSelected ? Colors.black : Colors.grey[300])),
          ],
        ),
      ),
    );
  }

  Widget _settingsSectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, right: 4),
      child: Text(title, style: GoogleFonts.cairo(fontSize: 13, fontWeight: FontWeight.bold, color: _accentColor)),
    );
  }
}

// =========================================================================
// مشغل الفيديو السينمائي الاحترافي
// يدعم: الإيماءات الثلاثية، قفل الشاشة، الترجمة التلقائية، PiP، مؤقت النوم، والتقاط الصور
// =========================================================================
class SubtitleEntry {
  final Duration start;
  final Duration end;
  final String text;
  SubtitleEntry(this.start, this.end, this.text);
}

class ProInAppVideoPlayerScreen extends StatefulWidget {
  final DownloadTaskModel task;
  final Color accentColor;
  final String? subtitlePath;
  final Function(int) onPositionUpdated;

  const ProInAppVideoPlayerScreen({
    Key? key,
    required this.task,
    required this.accentColor,
    this.subtitlePath,
    required this.onPositionUpdated,
  }) : super(key: key);

  @override
  State<ProInAppVideoPlayerScreen> createState() => _ProInAppVideoPlayerScreenState();
}

class _ProInAppVideoPlayerScreenState extends State<ProInAppVideoPlayerScreen> {
  late VideoPlayerController _controller;
  final GlobalKey _videoBoundaryKey = GlobalKey();
  double _playbackSpeed = 1.0;
  bool _controlsVisible = true;
  bool _isLocked = false;
  BoxFit _videoFit = BoxFit.contain;

  double _virtualVolume = 0.8;
  double _virtualBrightness = 0.7;
  String? _gestureFeedbackText;
  IconData? _gestureFeedbackIcon;

  Duration _dragStartPosition = Duration.zero;
  double _horizontalDragAccum = 0.0;

  Timer? _sleepTimer;
  int _sleepMinutesLeft = 0;

  List<SubtitleEntry> _subtitles = [];
  String _currentSubtitleText = '';

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _loadSubtitlesIfAny();
    _controller = VideoPlayerController.file(File(widget.task.savePath))
      ..initialize().then((_) {
        if (widget.task.lastPlaybackPositionMs > 0) {
          _controller.seekTo(Duration(milliseconds: widget.task.lastPlaybackPositionMs));
        }
        _controller.play();
        _controller.addListener(_onVideoTick);
        setState(() {});
      });
  }

  void _onVideoTick() {
    if (!mounted || _subtitles.isEmpty) return;
    final pos = _controller.value.position;
    String found = '';
    for (var sub in _subtitles) {
      if (pos >= sub.start && pos <= sub.end) {
        found = sub.text;
        break;
      }
    }
    if (found != _currentSubtitleText) {
      setState(() => _currentSubtitleText = found);
    }
  }

  Future<void> _loadSubtitlesIfAny() async {
    if (widget.subtitlePath == null) return;
    try {
      String raw = await File(widget.subtitlePath!).readAsString();
      List<SubtitleEntry> parsed = [];
      RegExp reg = RegExp(r'(\d{2}):(\d{2}):(\d{2})[,.](\d{3})\s-->\s(\d{2}):(\d{2}):(\d{2})[,.](\d{3})\r?\n([\s\S]*?)(?=\r?\n\r?\n|\z)');
      for (var m in reg.allMatches(raw)) {
        Duration start = Duration(
          hours: int.parse(m.group(1)!),
          minutes: int.parse(m.group(2)!),
          seconds: int.parse(m.group(3)!),
          milliseconds: int.parse(m.group(4)!),
        );
        Duration end = Duration(
          hours: int.parse(m.group(5)!),
          minutes: int.parse(m.group(6)!),
          seconds: int.parse(m.group(7)!),
          milliseconds: int.parse(m.group(8)!),
        );
        String txt = m.group(9)!.replaceAll(RegExp(r'<[^>]*>'), '').trim();
        parsed.add(SubtitleEntry(start, end, txt));
      }
      if (mounted) setState(() => _subtitles = parsed);
    } catch (_) {}
  }

  void _setSleepTimer(int minutes) {
    _sleepTimer?.cancel();
    setState(() => _sleepMinutesLeft = minutes);
    if (minutes <= 0) return;
    _sleepTimer = Timer(Duration(minutes: minutes), () {
      if (mounted && _controller.value.isPlaying) {
        _controller.pause();
        setState(() => _sleepMinutesLeft = 0);
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('سيتم إيقاف الفيديو تلقائياً بعد $minutes دقيقة', style: GoogleFonts.cairo())),
    );
  }

  Future<void> _captureFrameSnapshot() async {
    try {
      RenderRepaintBoundary? boundary = _videoBoundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return;
      ui.Image image = await boundary.toImage(pixelRatio: 2.0);
      ByteData? byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData != null) {
        Uint8List pngBytes = byteData.buffer.asUint8List();
        String snapPath = '/storage/emulated/0/Pictures/DropSnap_${DateTime.now().millisecondsSinceEpoch}.png';
        await File(snapPath).writeAsBytes(pngBytes);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('تم حفظ لقطة الشاشة في الصور', style: GoogleFonts.cairo())),
          );
        }
      }
    } catch (_) {}
  }

  String _formatDuration(Duration d) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    String mins = twoDigits(d.inMinutes.remainder(60));
    String secs = twoDigits(d.inSeconds.remainder(60));
    return d.inHours > 0 ? '${d.inHours}:$mins:$secs' : '$mins:$secs';
  }

  @override
  void dispose() {
    _sleepTimer?.cancel();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _controller.removeListener(_onVideoTick);
    if (_controller.value.isInitialized) {
      widget.onPositionUpdated(_controller.value.position.inMilliseconds);
    }
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;

    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTap: () => setState(() => _controlsVisible = !_controlsVisible),
        onDoubleTapDown: (details) {
          if (_isLocked || !_controller.value.isInitialized) return;
          bool isRight = details.globalPosition.dx > screenWidth / 2;
          Duration target = _controller.value.position + Duration(seconds: isRight ? 10 : -10);
          _controller.seekTo(target);
          setState(() {
            _gestureFeedbackIcon = isRight ? Icons.forward_10_rounded : Icons.replay_10_rounded;
            _gestureFeedbackText = isRight ? '+10 ثوانٍ' : '-10 ثوانٍ';
          });
          Future.delayed(const Duration(milliseconds: 700), () {
            if (mounted) setState(() => _gestureFeedbackText = null);
          });
        },
        onHorizontalDragStart: (_) {
          if (_isLocked || !_controller.value.isInitialized) return;
          _dragStartPosition = _controller.value.position;
          _horizontalDragAccum = 0.0;
        },
        onHorizontalDragUpdate: (details) {
          if (_isLocked || !_controller.value.isInitialized) return;
          _horizontalDragAccum += details.delta.dx;
          int deltaSeconds = (_horizontalDragAccum / 6).round();
          Duration target = _dragStartPosition + Duration(seconds: deltaSeconds);
          if (target < Duration.zero) target = Duration.zero;
          if (target > _controller.value.duration) target = _controller.value.duration;
          _controller.seekTo(target);
          setState(() {
            _gestureFeedbackIcon = deltaSeconds >= 0 ? Icons.fast_forward_rounded : Icons.fast_rewind_rounded;
            _gestureFeedbackText = '${_formatDuration(target)} (${deltaSeconds >= 0 ? '+' : ''}${deltaSeconds}ث)';
          });
        },
        onHorizontalDragEnd: (_) => setState(() => _gestureFeedbackText = null),
        onVerticalDragUpdate: (details) {
          if (_isLocked) return;
          bool isRightSide = details.globalPosition.dx > screenWidth / 2;
          double delta = -details.delta.dy / 250;
          setState(() {
            if (isRightSide) {
              _virtualVolume = (_virtualVolume + delta).clamp(0.0, 1.0);
              _controller.setVolume(_virtualVolume);
              _gestureFeedbackIcon = _virtualVolume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded;
              _gestureFeedbackText = 'الصوت ${(_virtualVolume * 100).toInt()}%';
            } else {
              _virtualBrightness = (_virtualBrightness + delta).clamp(0.1, 1.0);
              _gestureFeedbackIcon = Icons.brightness_6_rounded;
              _gestureFeedbackText = 'السطوع ${(_virtualBrightness * 100).toInt()}%';
            }
          });
        },
        onVerticalDragEnd: (_) => setState(() => _gestureFeedbackText = null),
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (_controller.value.isInitialized)
              RepaintBoundary(
                key: _videoBoundaryKey,
                child: SizedBox.expand(
                  child: FittedBox(
                    fit: _videoFit,
                    child: SizedBox(
                      width: _controller.value.size.width,
                      height: _controller.value.size.height,
                      child: VideoPlayer(_controller),
                    ),
                  ),
                ),
              )
            else
              CircularProgressIndicator(color: widget.accentColor),

            IgnorePointer(
              child: Container(color: Colors.black.withOpacity((1.0 - _virtualBrightness) * 0.65)),
            ),

            if (_currentSubtitleText.isNotEmpty)
              Positioned(
                bottom: _controlsVisible ? 95 : 32,
                left: 20,
                right: 20,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(color: Colors.black.withOpacity(0.7), borderRadius: BorderRadius.circular(8)),
                    child: Text(
                      _currentSubtitleText,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.cairo(fontSize: 15, color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ),

            if (_gestureFeedbackText != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(16), border: Border.all(color: widget.accentColor)),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(_gestureFeedbackIcon, color: widget.accentColor, size: 32),
                    const SizedBox(height: 6),
                    Text(_gestureFeedbackText!, style: GoogleFonts.cairo(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
                  ],
                ),
              ),

            if (_controlsVisible) ...[
              if (!_isLocked)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(12, 24, 12, 12),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(colors: [Colors.black87, Colors.transparent], begin: Alignment.topCenter, end: Alignment.bottomCenter),
                    ),
                    child: Row(
                      children: [
                        IconButton(icon: const Icon(Icons.arrow_back_rounded, color: Colors.white), onPressed: () => Navigator.pop(context)),
                        Expanded(child: Text(widget.task.fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: GoogleFonts.cairo(fontSize: 14, fontWeight: FontWeight.bold))),
                        IconButton(
                          icon: const Icon(Icons.camera_alt_outlined, color: Colors.white),
                          tooltip: 'التقاط لقطة شاشة',
                          onPressed: _captureFrameSnapshot,
                        ),
                        PopupMenuButton<int>(
                          icon: Icon(Icons.bedtime_outlined, color: _sleepMinutesLeft > 0 ? Colors.amber : Colors.white),
                          tooltip: 'مؤقت النوم',
                          onSelected: _setSleepTimer,
                          itemBuilder: (_) => [
                            PopupMenuItem(value: 0, child: Text('إيقاف المؤقت', style: GoogleFonts.cairo(fontSize: 12))),
                            PopupMenuItem(value: 15, child: Text('15 دقيقة', style: GoogleFonts.cairo(fontSize: 12))),
                            PopupMenuItem(value: 30, child: Text('30 دقيقة', style: GoogleFonts.cairo(fontSize: 12))),
                            PopupMenuItem(value: 60, child: Text('60 دقيقة', style: GoogleFonts.cairo(fontSize: 12))),
                          ],
                        ),
                        IconButton(
                          icon: Icon(Icons.picture_in_picture_alt_rounded, color: widget.accentColor),
                          tooltip: 'نافذة عائمة PiP',
                          onPressed: () async {
                            try {
                              await nativeChannel.invokeMethod('enterPiP');
                            } catch (_) {}
                          },
                        ),
                        PopupMenuButton<double>(
                          initialValue: _playbackSpeed,
                          onSelected: (speed) {
                            setState(() => _playbackSpeed = speed);
                            _controller.setPlaybackSpeed(speed);
                          },
                          itemBuilder: (_) => [0.5, 1.0, 1.25, 1.5, 2.0, 2.5].map((s) => PopupMenuItem(value: s, child: Text('${s}x'))).toList(),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(color: Colors.white12, borderRadius: BorderRadius.circular(8)),
                            child: Text('${_playbackSpeed}x', style: TextStyle(color: widget.accentColor, fontWeight: FontWeight.bold, fontSize: 12)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              Positioned(
                right: 16,
                child: IconButton(
                  style: IconButton.styleFrom(backgroundColor: Colors.black54),
                  icon: Icon(_isLocked ? Icons.lock_rounded : Icons.lock_open_rounded, color: _isLocked ? Colors.amber : Colors.white),
                  onPressed: () => setState(() => _isLocked = !_isLocked),
                ),
              ),

              if (!_isLocked && _controller.value.isInitialized)
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(colors: [Colors.transparent, Colors.black87], begin: Alignment.topCenter, end: Alignment.bottomCenter),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Text(_formatDuration(_controller.value.position), style: const TextStyle(fontSize: 11, color: Colors.white70)),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                                child: VideoProgressIndicator(
                                  _controller,
                                  allowScrubbing: true,
                                  colors: VideoProgressColors(playedColor: widget.accentColor, bufferedColor: Colors.white24),
                                ),
                              ),
                            ),
                            Text(_formatDuration(_controller.value.duration), style: const TextStyle(fontSize: 11, color: Colors.white70)),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.replay_10_rounded, color: Colors.white, size: 28),
                              onPressed: () => _controller.seekTo(_controller.value.position - const Duration(seconds: 10)),
                            ),
                            FloatingActionButton.small(
                              backgroundColor: widget.accentColor,
                              onPressed: () => setState(() => _controller.value.isPlaying ? _controller.pause() : _controller.play()),
                              child: Icon(_controller.value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.black, size: 28),
                            ),
                            IconButton(
                              icon: const Icon(Icons.forward_10_rounded, color: Colors.white, size: 28),
                              onPressed: () => _controller.seekTo(_controller.value.position + const Duration(seconds: 10)),
                            ),
                            IconButton(
                              icon: const Icon(Icons.aspect_ratio_rounded, color: Colors.white, size: 24),
                              tooltip: 'تغيير أبعاد الشاشة',
                              onPressed: () {
                                setState(() {
                                  if (_videoFit == BoxFit.contain) {
                                    _videoFit = BoxFit.cover;
                                  } else if (_videoFit == BoxFit.cover) {
                                    _videoFit = BoxFit.fill;
                                  } else {
                                    _videoFit = BoxFit.contain;
                                  }
                                });
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
