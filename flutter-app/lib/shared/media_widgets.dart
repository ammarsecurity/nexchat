import 'dart:async';
import 'dart:io' show File;
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'package:audioplayers/audioplayers.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../core/i18n/i18n.dart';
import '../core/network/api_client.dart';
import '../core/theme/app_colors.dart';
import '../services/media.dart';
import '../services/secure_screen.dart';
import 'widgets.dart';
import '../core/theme/tokens.dart';

/// Decode width for images shown inside message bubbles (full-screen viewer uses the original).
const bubbleImageCacheWidth = 800;

ImageProvider mediaImage(String url, {int? cacheWidth}) {
  // Never touch dart:io Platform on web — Platform.isIOS throws and paints a gray ErrorWidget
  // that fills the chat list (release builds).
  final isLocalFile = !kIsWeb &&
      (url.startsWith('/data') ||
          url.startsWith('file:') ||
          (defaultTargetPlatform == TargetPlatform.iOS && url.startsWith('/var')));

  final ImageProvider provider;
  if (isLocalFile) {
    provider = FileImage(File(url.replaceFirst('file://', '')));
  } else {
    final absolute = Api.absoluteUrl(url);
    provider = CachedNetworkImageProvider(absolute ?? url);
  }
  return ResizeImage.resizeIfNeeded(cacheWidth, null, provider);
}

/// A protected image never enters cached_network_image's persistent disk cache.
/// Its decoded in-memory image is evicted as soon as the viewer is dismissed.
class ViewOnceImage extends StatefulWidget {
  const ViewOnceImage({super.key, required this.url});
  final String url;
  @override
  State<ViewOnceImage> createState() => _ViewOnceImageState();
}

class _ViewOnceImageState extends State<ViewOnceImage> {
  MemoryImage? _image;
  bool _failed = false;
  final _cancel = CancelToken();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      if (!isViewOnceDelivery(widget.url)) throw ArgumentError('Invalid protected media URL');
      final response = await Api.dio.get<List<int>>(Api.absoluteUrl(widget.url)!,
        cancelToken: _cancel,
        options: Options(responseType: ResponseType.bytes, followRedirects: false, headers: {'Cache-Control': 'no-store'}));
      if (!mounted) return;
      final bytes = response.data;
      if (bytes == null || bytes.isEmpty) throw StateError('Empty media');
      setState(() => _image = MemoryImage(Uint8List.fromList(bytes)));
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _cancel.cancel();
    _image?.evict();
    _image = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _image != null
      ? Image(image: _image!, fit: BoxFit.contain)
      : _failed
          ? const Icon(Icons.broken_image_outlined, color: Colors.white70)
          : const CircularProgressIndicator(color: Colors.white);
}

final _chatUrlRe = RegExp(r'(https?://[^\s<>]+)|(www\.[^\s<>]+)', caseSensitive: false);

String _normalizeChatUrl(String raw) {
  var u = raw.trim();
  while (u.isNotEmpty && '.,);]}>\'\"'.contains(u[u.length - 1])) {
    u = u.substring(0, u.length - 1);
  }
  if (u.startsWith('www.')) u = 'https://$u';
  return u;
}

/// All http(s)/www URLs in [text], normalized.
List<String> extractChatUrls(String text) {
  final out = <String>[];
  for (final m in _chatUrlRe.allMatches(text)) {
    final href = _normalizeChatUrl(m.group(0)!);
    if (href.isNotEmpty && !out.contains(href)) out.add(href);
  }
  return out;
}

/// If [text] is only a single URL (optional surrounding whitespace), return it.
String? extractLoneChatUrl(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return null;
  final urls = extractChatUrls(trimmed);
  if (urls.length != 1) return null;
  final only = _normalizeChatUrl(trimmed);
  return only == urls.first ? urls.first : null;
}

/// Compact WhatsApp-style link card (domain + path + favicon) — avoids ugly raw URL wraps.
class ChatLinkPreview extends StatelessWidget {
  const ChatLinkPreview({super.key, required this.url, required this.mine, required this.fg});
  final String url;
  final bool mine;
  final Color fg;

  Future<void> _open() async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final uri = Uri.tryParse(url);
    final host = (uri?.host.isNotEmpty == true ? uri!.host : url)
        .replaceFirst(RegExp(r'^www\.', caseSensitive: false), '');
    final path = () {
      if (uri == null) return url;
      final p = uri.path;
      final q = uri.hasQuery ? '?${uri.query}' : '';
      final combined = '$p$q';
      if (combined.isEmpty || combined == '/') return url;
      return combined;
    }();
    final favicon = host.isEmpty
        ? null
        : 'https://www.google.com/s2/favicons?domain=${Uri.encodeComponent(host)}&sz=64';
    final accent = mine ? Colors.white : const Color(0xFF6C63FF);
    final panel = mine ? Colors.white.withValues(alpha: 0.16) : const Color(0x146C63FF);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _open,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Ink(
          width: 248,
          decoration: BoxDecoration(
            color: panel,
            borderRadius: BorderRadius.circular(AppRadius.sm),
            border: BorderDirectional(start: BorderSide(color: accent.withValues(alpha: 0.85), width: 3)),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    child: ColoredBox(
                      color: mine ? Colors.white.withValues(alpha: 0.18) : Colors.white,
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: favicon == null
                            ? Icon(LucideIcons.link, size: 20, color: accent)
                            : CachedNetworkImage(
                                imageUrl: favicon,
                                fit: BoxFit.contain,
                                memCacheWidth: 64,
                                errorWidget: (_, _, _) => Icon(LucideIcons.link, size: 20, color: accent),
                                placeholder: (_, _) => Icon(LucideIcons.link, size: 18, color: accent.withValues(alpha: 0.5)),
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          host,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: fg, fontSize: AppFontSize.body, fontWeight: FontWeight.w800, height: 1.2),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          path,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: fg.withValues(alpha: 0.78), fontSize: AppFontSize.label, height: 1.25),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(LucideIcons.externalLink, size: 16, color: fg.withValues(alpha: 0.75)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// linkifyText() — URLs become tappable spans.
class LinkifiedText extends StatefulWidget {
  const LinkifiedText(this.text, {super.key, required this.style, required this.linkColor});
  final String text;
  final TextStyle style;
  final Color linkColor;

  @override
  State<LinkifiedText> createState() => _LinkifiedTextState();
}

class _LinkifiedTextState extends State<LinkifiedText> {
  final _recognizers = <TapGestureRecognizer>[];

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
    final spans = <InlineSpan>[];
    var last = 0;
    for (final m in _chatUrlRe.allMatches(widget.text)) {
      if (m.start > last) spans.add(TextSpan(text: widget.text.substring(last, m.start)));
      final match = m.group(0)!;
      final href = _normalizeChatUrl(match);
      final rec = TapGestureRecognizer()..onTap = () => launchUrl(Uri.parse(href), mode: LaunchMode.externalApplication);
      _recognizers.add(rec);
      // Prefer a readable host label when the raw URL is long.
      final label = () {
        final uri = Uri.tryParse(href);
        if (uri == null || match.length < 42) return match;
        final host = uri.host.replaceFirst(RegExp(r'^www\.', caseSensitive: false), '');
        return host.isEmpty ? match : host;
      }();
      spans.add(TextSpan(
        text: label,
        recognizer: rec,
        style: TextStyle(color: widget.linkColor, decoration: TextDecoration.underline, fontWeight: FontWeight.w600),
      ));
      last = m.end;
    }
    if (last < widget.text.length) spans.add(TextSpan(text: widget.text.substring(last)));
    return Text.rich(TextSpan(style: widget.style, children: spans));
  }
}

String formatAudioDuration(Duration? d) {
  if (d == null || d.inMilliseconds <= 0) return '0:00';
  final s = d.inSeconds;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// One global audio player so starting a clip pauses the previous one (like the Vue page).
class _AudioHub {
  static AudioPlayer? current;
}

class AudioBubble extends StatefulWidget {
  const AudioBubble({super.key, required this.url, required this.mine});
  final String url;
  final bool mine;

  @override
  State<AudioBubble> createState() => _AudioBubbleState();
}

class _AudioBubbleState extends State<AudioBubble> {
  final _player = AudioPlayer();
  Duration _pos = Duration.zero;
  Duration? _dur;
  bool _playing = false;
  final _subs = <StreamSubscription<dynamic>>[];

  @override
  void initState() {
    super.initState();
    _subs.add(_player.onPositionChanged.listen((p) => setState(() => _pos = p)));
    _subs.add(_player.onDurationChanged.listen((d) => setState(() => _dur = d)));
    _subs.add(_player.onPlayerStateChanged.listen((s) => setState(() => _playing = s == PlayerState.playing)));
    _subs.add(_player.onPlayerComplete.listen((_) => setState(() => _pos = Duration.zero)));
    _setSource();
  }

  Future<void> _setSource() async {
    try {
      final u = widget.url;
      if (!kIsWeb && u.startsWith('/') && !u.startsWith('/uploads') && File(u).existsSync()) {
        await _player.setSourceDeviceFile(u);
      } else {
        await _player.setSourceUrl(Api.absoluteUrl(u)!);
      }
      final d = await _player.getDuration();
      if (mounted && d != null) setState(() => _dur = d);
    } catch (_) {}
  }

  @override
  void didUpdateWidget(AudioBubble old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) _setSource();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    if (_AudioHub.current == _player) _AudioHub.current = null;
    _player.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_playing) {
      await _player.pause();
      return;
    }
    if (_AudioHub.current != null && _AudioHub.current != _player) await _AudioHub.current!.pause();
    _AudioHub.current = _player;
    await _player.resume();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fg = widget.mine ? Colors.white : c.primary;
    final pct = (_dur == null || _dur!.inMilliseconds == 0) ? 0.0 : (_pos.inMilliseconds / _dur!.inMilliseconds).clamp(0.0, 1.0);
    return SizedBox(
      width: 220,
      child: Row(children: [
        Material(
          color: widget.mine ? Colors.white.withValues(alpha: 0.22) : c.primarySoft,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: _toggle,
            child: SizedBox(
              width: 40,
              height: 40,
              child: Icon(_playing ? LucideIcons.pause : LucideIcons.play, size: 18, color: fg),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.xxs),
              child: LinearProgressIndicator(
                value: pct,
                minHeight: 4,
                backgroundColor: widget.mine ? Colors.white.withValues(alpha: 0.3) : c.border,
                valueColor: AlwaysStoppedAnimation(fg),
              ),
            ),
            const SizedBox(height: 6),
            Text('${formatAudioDuration(_pos)} / ${formatAudioDuration(_dur)}',
                style: TextStyle(fontSize: AppFontSize.caption, color: widget.mine ? Colors.white70 : c.textMuted)),
          ]),
        ),
      ]),
    );
  }
}

/// AlbumMessageBubble.vue
class AlbumGrid extends StatelessWidget {
  const AlbumGrid({super.key, required this.urls, required this.onOpen});
  final List<String> urls;
  final ValueChanged<int> onOpen;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final shown = urls.take(4).toList();
    final extra = urls.length - 4;
    Widget tile(int i) => GestureDetector(
          onTap: () => onOpen(i),
          child: Stack(fit: StackFit.expand, children: [
            Container(color: c.bgElevated, child: Image(image: mediaImage(shown[i], cacheWidth: bubbleImageCacheWidth), fit: BoxFit.cover)),
            if (i == 3 && extra > 0)
              Container(
                color: const Color(0x8C000000),
                alignment: Alignment.center,
                child: Text('+$extra', style: const TextStyle(color: Colors.white, fontSize: AppFontSize.headlineLg, fontWeight: FontWeight.w700)),
              ),
          ]),
        );
    const gap = 3.0;
    final w = (MediaQuery.sizeOf(context).width * 0.72).clamp(0.0, 280.0);
    final half = (w - gap) / 2;
    Widget grid;
    switch (shown.length) {
      case 1:
        grid = SizedBox(width: w, height: w, child: tile(0));
      case 2:
        grid = Row(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(width: half, height: half, child: tile(0)),
          const SizedBox(width: gap),
          SizedBox(width: half, height: half, child: tile(1)),
        ]);
      case 3:
        grid = Row(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(width: half, height: w, child: tile(0)),
          const SizedBox(width: gap),
          Column(children: [
            SizedBox(width: half, height: half, child: tile(1)),
            const SizedBox(height: gap),
            SizedBox(width: half, height: half, child: tile(2)),
          ]),
        ]);
      default:
        grid = Column(mainAxisSize: MainAxisSize.min, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(width: half, height: half, child: tile(0)),
            const SizedBox(width: gap),
            SizedBox(width: half, height: half, child: tile(1)),
          ]),
          const SizedBox(height: gap),
          Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(width: half, height: half, child: tile(2)),
            const SizedBox(width: gap),
            SizedBox(width: half, height: half, child: tile(3)),
          ]),
        ]);
    }
    return ClipRRect(borderRadius: BorderRadius.circular(AppRadius.sm), child: grid);
  }
}

/// ShortFilmMessageBubble.vue
class ShortFilmCard extends StatelessWidget {
  const ShortFilmCard({super.key, required this.title, this.thumbnailUrl, required this.onOpen, this.mine = false});
  final String title;
  final String? thumbnailUrl;
  final VoidCallback onOpen;
  /// Kept for call-site compatibility; card uses its own surface colors.
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return GestureDetector(
      onTap: onOpen,
      child: Container(
        width: 260,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.bgElevated,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          boxShadow: const [BoxShadow(color: Color(0x1F000000), blurRadius: 12, offset: Offset(0, 2))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: Stack(fit: StackFit.expand, children: [
              if (thumbnailUrl != null)
                Image(image: mediaImage(thumbnailUrl!, cacheWidth: bubbleImageCacheWidth), fit: BoxFit.cover)
              else
                Container(
                  decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0x336C63FF), Color(0x1FFF6584)])),
                  child: Icon(LucideIcons.film, size: 28, color: c.primary),
                ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.center, colors: [Color(0x8C000000), Color(0x00000000)]),
                ),
              ),
              Center(
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: const BoxDecoration(
                    color: Color(0xE66C63FF),
                    shape: BoxShape.circle,
                    boxShadow: [BoxShadow(color: Color(0x59000000), blurRadius: 14, offset: Offset(0, 4))],
                  ),
                  child: const Icon(Icons.play_arrow_rounded, size: 26, color: Colors.white),
                ),
              ),
            ]),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
            // Own surface (not the bubble gradient) — always use theme text for contrast in light/dark.
            color: c.bgCard,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t('shortFilms.title').toUpperCase(),
                  style: TextStyle(fontSize: AppFontSize.micro, fontWeight: FontWeight.w700, color: c.primaryHover)),
              const SizedBox(height: 4),
              Text(title.isEmpty ? t('shortFilms.title') : title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: AppFontSize.body, fontWeight: FontWeight.w700, height: 1.35, color: c.textPrimary)),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Inline chat video with tap-to-play and an expand button.
class ChatVideo extends StatefulWidget {
  const ChatVideo({super.key, required this.url, required this.onExpand});
  final String url;
  final VoidCallback onExpand;

  @override
  State<ChatVideo> createState() => _ChatVideoState();
}

class _ChatVideoState extends State<ChatVideo> {
  VideoPlayerController? _ctrl;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    final u = widget.url;
    _ctrl = (!kIsWeb && u.startsWith('/') && !u.startsWith('/uploads'))
        ? VideoPlayerController.file(File(u))
        : VideoPlayerController.networkUrl(Uri.parse(Api.absoluteUrl(u)!));
    _ctrl!.initialize().then((_) {
      if (mounted) setState(() => _ready = true);
    }).catchError((_) {});
    _ctrl!.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = _ctrl!;
    final playing = ctrl.value.isPlaying;
    final ratio = _ready && ctrl.value.aspectRatio > 0 ? ctrl.value.aspectRatio : 16 / 9;
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 260, maxHeight: 340),
        child: AspectRatio(
          aspectRatio: ratio,
          child: Stack(fit: StackFit.expand, children: [
            Container(color: Colors.black, child: _ready ? VideoPlayer(ctrl) : null),
            GestureDetector(
              onTap: () {
                if (playing) {
                  ctrl.pause();
                } else {
                  ctrl.play();
                }
              },
              child: playing
                  ? const SizedBox.expand()
                  : Container(
                      color: const Color(0x33000000),
                      alignment: Alignment.center,
                      child: Container(
                        width: 56,
                        height: 56,
                        decoration: const BoxDecoration(color: Color(0x99000000), shape: BoxShape.circle),
                        child: const Icon(Icons.play_arrow_rounded, size: 36, color: Colors.white),
                      ),
                    ),
            ),
            PositionedDirectional(
              top: 8,
              end: 8,
              child: GestureDetector(
                onTap: () {
                  ctrl.pause();
                  widget.onExpand();
                },
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(color: const Color(0x80000000), borderRadius: BorderRadius.circular(AppRadius.xs)),
                  child: const Icon(LucideIcons.maximize2, size: 16, color: Colors.white),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Full-screen image viewer with album paging and download (image-modal in ConversationChatView.vue).
Future<void> showImageViewer(
  BuildContext context,
  List<String> urls, {
  int start = 0,
  bool allowDownload = true,
  VoidCallback? onScreenshot,
}) {
  return Navigator.of(context, rootNavigator: true).push(PageRouteBuilder<void>(
    opaque: false,
    barrierColor: Colors.black,
    pageBuilder: (_, _, _) => _ImageViewer(
      urls: urls,
      start: start,
      allowDownload: allowDownload,
      onScreenshot: onScreenshot,
    ),
    transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
  ));
}

class _ImageViewer extends StatefulWidget {
  const _ImageViewer({
    required this.urls,
    required this.start,
    this.allowDownload = true,
    this.onScreenshot,
  });
  final List<String> urls;
  final int start;
  final bool allowDownload;
  final VoidCallback? onScreenshot;

  @override
  State<_ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends State<_ImageViewer> with WidgetsBindingObserver {
  bool get _protected => widget.urls.any(isViewOnceDelivery);
  bool _protectedClosed = false;
  late final _page = PageController(initialPage: widget.start);
  late int _index = widget.start;
  bool _downloading = false;
  void Function()? _prevScreenshot;

  @override
  void initState() {
    super.initState();
    if (_protected) WidgetsBinding.instance.addObserver(this);
    if (widget.onScreenshot != null) {
      SecureScreen.ensureHandler();
      _prevScreenshot = SecureScreen.onScreenshot;
      SecureScreen.onScreenshot = widget.onScreenshot;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_protected && state != AppLifecycleState.resumed) {
      // Backgrounding can suspend route animations before dispose. Revoke now.
      _closeProtected();
      if (mounted) {
        setState(() {});
        if (ModalRoute.of(context)?.isCurrent == true) Navigator.of(context).pop();
      }
    }
  }

  void _closeProtected() {
    if (!_protected || _protectedClosed) return;
    _protectedClosed = true;
    for (final url in widget.urls.where(isViewOnceDelivery)) {
      unawaited(closeViewOnceDelivery(url));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _closeProtected();
    if (widget.onScreenshot != null) {
      SecureScreen.onScreenshot = _prevScreenshot;
    }
    _page.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() task) async {
    if (_downloading) return;
    setState(() => _downloading = true);
    try {
      await task();
      if (mounted) showToast(context, t('conversationChat.downloadSuccess'));
    } catch (_) {
      if (mounted) showToast(context, t('conversationChat.downloadFailed'), error: true);
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  void _download() {
    if (widget.urls.length == 1) {
      _run(() => downloadMediaUrl(widget.urls.first));
      return;
    }
    showAppSheet<void>(
      context,
      builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
        Text(t('conversationChat.downloadChoose'), style: TextStyle(fontWeight: FontWeight.w700, color: ctx.colors.textPrimary)),
        SheetAction(
          icon: LucideIcons.download,
          label: '${t('conversationChat.downloadCurrentPhoto')}  ·  ${_index + 1}/${widget.urls.length}',
          onTap: () {
            Navigator.pop(ctx);
            _run(() => downloadMediaUrl(widget.urls[_index], filename: 'album-${_index + 1}.jpg'));
          },
        ),
        SheetAction(
          icon: LucideIcons.images,
          label: '${t('conversationChat.downloadAllPhotos')}  ·  ${widget.urls.length}',
          onTap: () {
            Navigator.pop(ctx);
            _run(() => downloadAlbumImages(widget.urls));
          },
        ),
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(t('common.cancel'))),
        const SizedBox(height: 8),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_protectedClosed) return const Scaffold(backgroundColor: Colors.black);
    final multi = widget.urls.length > 1;
    final pad = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(children: [
        PageView.builder(
          controller: _page,
          itemCount: widget.urls.length,
          onPageChanged: (i) => setState(() => _index = i),
          itemBuilder: (_, i) => InteractiveViewer(
            minScale: 1,
            maxScale: 4,
            child: Center(child: isViewOnceDelivery(widget.urls[i])
                ? ViewOnceImage(url: widget.urls[i])
                : Image(image: mediaImage(widget.urls[i]), fit: BoxFit.contain)),
          ),
        ),
        Positioned(
          top: pad.top + 8,
          left: 12,
          right: 12,
          child: Row(children: [
            if (multi)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(color: const Color(0x66000000), borderRadius: BorderRadius.circular(AppRadius.pill)),
                child: Text(t('conversationChat.albumViewerCounter', {'current': _index + 1, 'total': widget.urls.length}),
                    style: const TextStyle(color: Colors.white, fontSize: AppFontSize.bodySm)),
              ),
            const Spacer(),
            if (widget.allowDownload && !_protected)
              IconButton(
                onPressed: _downloading ? null : _download,
                icon: const Icon(LucideIcons.download, color: Colors.white, size: 20),
              ),
            IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(LucideIcons.x, color: Colors.white, size: 22)),
          ]),
        ),
        if (multi && widget.urls.length <= 12)
          Positioned(
            bottom: pad.bottom + 20,
            left: 0,
            right: 0,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (var i = 0; i < widget.urls.length; i++)
                GestureDetector(
                  onTap: () => _page.animateToPage(i, duration: const Duration(milliseconds: 250), curve: Curves.easeOut),
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: i == _index ? 18 : 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: i == _index ? Colors.white : Colors.white38,
                      borderRadius: BorderRadius.circular(AppRadius.xxs),
                    ),
                  ),
                ),
            ]),
          ),
      ]),
    );
  }
}

/// Full-screen video modal.
Future<void> showVideoViewer(
  BuildContext context,
  String url, {
  bool allowDownload = true,
  VoidCallback? onScreenshot,
}) {
  return Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (_) => _VideoViewer(url: url, allowDownload: allowDownload, onScreenshot: onScreenshot),
  ));
}

class _VideoViewer extends StatefulWidget {
  const _VideoViewer({required this.url, this.allowDownload = true, this.onScreenshot});
  final String url;
  final bool allowDownload;
  final VoidCallback? onScreenshot;

  @override
  State<_VideoViewer> createState() => _VideoViewerState();
}

class _VideoViewerState extends State<_VideoViewer> with WidgetsBindingObserver {
  bool get _protected => isViewOnceDelivery(widget.url);
  bool _protectedClosed = false;
  late final VideoPlayerController _ctrl = VideoPlayerController.networkUrl(
    Uri.parse(Api.absoluteUrl(widget.url)!),
    httpHeaders: _protected ? Api.mediaAuthHeaders(widget.url) : const {},
  );
  bool _ready = false;
  bool _failed = false;
  bool _downloading = false;
  void Function()? _prevScreenshot;

  @override
  void initState() {
    super.initState();
    if (_protected) WidgetsBinding.instance.addObserver(this);
    if (widget.onScreenshot != null) {
      SecureScreen.ensureHandler();
      _prevScreenshot = SecureScreen.onScreenshot;
      SecureScreen.onScreenshot = widget.onScreenshot;
    }
    _ctrl.initialize().then((_) {
      if (!mounted || _protectedClosed) return;
      setState(() => _ready = true);
      _ctrl.play();
    }).catchError((Object _) {
      if (mounted) setState(() => _failed = true);
    });
    _ctrl.addListener(() {
      if (mounted) setState(() {});
    });
  }

  Future<void> _download() async {
    if (!widget.allowDownload || _protected || _downloading) return;
    setState(() => _downloading = true);
    try {
      await downloadMediaUrl(widget.url, kind: 'video');
      if (mounted) showToast(context, t('conversationChat.downloadSuccess'));
    } catch (_) {
      if (mounted) showToast(context, t('conversationChat.downloadFailed'), error: true);
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_protected && state != AppLifecycleState.resumed) {
      _closeProtected();
      unawaited(_ctrl.pause().catchError((Object _) {}));
      if (mounted) {
        setState(() {});
        if (ModalRoute.of(context)?.isCurrent == true) Navigator.of(context).pop();
      }
    }
  }

  void _closeProtected() {
    if (!_protected || _protectedClosed) return;
    _protectedClosed = true;
    unawaited(closeViewOnceDelivery(widget.url));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _closeProtected();
    if (widget.onScreenshot != null) {
      SecureScreen.onScreenshot = _prevScreenshot;
    }
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_protectedClosed) return const Scaffold(backgroundColor: Colors.black);
    final v = _ctrl.value;
    final pad = MediaQuery.paddingOf(context);
    final pct = v.duration.inMilliseconds == 0 ? 0.0 : v.position.inMilliseconds / v.duration.inMilliseconds;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(children: [
        Center(
          child: _ready
              ? GestureDetector(
                  onTap: () => v.isPlaying ? _ctrl.pause() : _ctrl.play(),
                  child: AspectRatio(aspectRatio: v.aspectRatio, child: VideoPlayer(_ctrl)),
                )
              : _failed || v.hasError
                  ? Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(LucideIcons.circleAlert, color: Colors.white70, size: 40),
                      const SizedBox(height: 10),
                      Text(t('common.error'), style: const TextStyle(color: Colors.white70)),
                    ])
                  : const CircularProgressIndicator(color: Colors.white),
        ),
        Positioned(
          top: pad.top + 8,
          right: 8,
          left: 8,
          child: Row(children: [
            IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(LucideIcons.x, color: Colors.white)),
            const Spacer(),
            if (widget.allowDownload && !_protected)
              IconButton(
                onPressed: _downloading ? null : _download,
                icon: _downloading
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(LucideIcons.download, color: Colors.white, size: 20),
              ),
          ]),
        ),
        Positioned(
          bottom: pad.bottom + 16,
          left: 16,
          right: 16,
          child: Row(children: [
            IconButton(
              onPressed: () => v.isPlaying ? _ctrl.pause() : _ctrl.play(),
              icon: Icon(v.isPlaying ? LucideIcons.pause : LucideIcons.play, color: Colors.white),
            ),
            Expanded(
              child: GestureDetector(
                onTapDown: (d) {
                  final box = context.findRenderObject() as RenderBox?;
                  if (box == null || v.duration == Duration.zero) return;
                  final w = box.size.width - 32 - 96;
                  final x = (d.localPosition.dx / w).clamp(0.0, 1.0);
                  _ctrl.seekTo(v.duration * x);
                },
                child: LinearProgressIndicator(
                  value: pct.clamp(0.0, 1.0),
                  minHeight: 4,
                  backgroundColor: Colors.white24,
                  valueColor: const AlwaysStoppedAnimation(Colors.white),
                ),
              ),
            ),
            IconButton(
              onPressed: () => _ctrl.setVolume(v.volume > 0 ? 0 : 1),
              icon: Icon(v.volume > 0 ? LucideIcons.volume2 : LucideIcons.volumeX, color: Colors.white),
            ),
          ]),
        ),
      ]),
    );
  }
}
