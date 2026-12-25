import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/panel_client.dart';
import '../../core/api/user_error.dart';
import '../../core/session/session_controller.dart';
import '../theme/app_theme.dart';

class NoticeDialog extends StatefulWidget {
  const NoticeDialog({super.key, required this.session});

  final SessionController session;

  @override
  State<NoticeDialog> createState() => _NoticeDialogState();
}

class _NoticeDialogState extends State<NoticeDialog> {
  List<PanelNotice> _notices = const <PanelNotice>[];
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    widget.session.beginNoticeViewing();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_load());
    });
  }

  @override
  void dispose() {
    widget.session.endNoticeViewing();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final panel = widget.session.panel;
      if (panel == null) throw StateError('请先登录黑曜加速器账号');
      final notices = await panel.fetchNotices();
      if (!mounted) return;
      setState(() => _notices = notices);
      await widget.session.markNoticesRead(notices);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: Colors.white,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640, maxHeight: 550),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '系统公告',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
                  ),
                ),
                IconButton(
                  tooltip: '刷新公告',
                  onPressed: _loading ? null : _load,
                  icon: const Icon(Icons.refresh_rounded),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 5),
            Expanded(child: _body()),
          ],
        ),
      ),
    ),
  );

  Widget _body() {
    if (_loading && _notices.isEmpty) {
      return const Center(
        child: SizedBox.square(
          dimension: 23,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (_error != null && _notices.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              userFacingError(_error!),
              style: const TextStyle(color: HeiyaoColors.muted),
            ),
            const SizedBox(height: 9),
            TextButton(onPressed: _load, child: const Text('重试')),
          ],
        ),
      );
    }
    if (_notices.isEmpty) {
      return const Center(
        child: Text('当前暂无公告', style: TextStyle(color: HeiyaoColors.muted)),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.only(top: 5, bottom: 3),
      itemCount: _notices.length,
      separatorBuilder: (_, _) => const SizedBox(height: 9),
      itemBuilder: (context, index) => _NoticeCard(notice: _notices[index]),
    );
  }
}

class _NoticeCard extends StatefulWidget {
  const _NoticeCard({required this.notice});

  final PanelNotice notice;

  @override
  State<_NoticeCard> createState() => _NoticeCardState();
}

class _NoticeCardState extends State<_NoticeCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final summary = _htmlToText(widget.notice.content);
    return Container(
      decoration: BoxDecoration(
        color: HeiyaoColors.background,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: HeiyaoColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(15),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 11),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.notice.title.isEmpty
                              ? '系统公告'
                              : widget.notice.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _formatDate(widget.notice.createdAt),
                          style: const TextStyle(
                            color: HeiyaoColors.muted,
                            fontSize: 10,
                          ),
                        ),
                        if (!_expanded && summary.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            summary,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: HeiyaoColors.muted,
                              fontSize: 11,
                              height: 1.35,
                            ),
                          ),
                        ],
                        if (widget.notice.tags.isNotEmpty) ...[
                          const SizedBox(height: 7),
                          Wrap(
                            spacing: 5,
                            runSpacing: 5,
                            children: [
                              for (final tag in widget.notice.tags)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: HeiyaoColors.primarySoft,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    tag,
                                    style: const TextStyle(
                                      color: HeiyaoColors.primary,
                                      fontSize: 9,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    _expanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    color: HeiyaoColors.muted,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.notice.imageUrl.trim().isNotEmpty) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(11),
                      child: Image.network(
                        widget.notice.imageUrl,
                        width: double.infinity,
                        height: 150,
                        fit: BoxFit.cover,
                        errorBuilder: (context, error, stackTrace) =>
                            const SizedBox.shrink(),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  _NoticeBody(content: widget.notice.content),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _NoticeBody extends StatefulWidget {
  const _NoticeBody({required this.content});

  final String content;

  @override
  State<_NoticeBody> createState() => _NoticeBodyState();
}

class _NoticeBodyState extends State<_NoticeBody> {
  final List<TapGestureRecognizer> _recognizers = <TapGestureRecognizer>[];

  @override
  void dispose() {
    _clearRecognizers();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _NoticeBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    _clearRecognizers();
  }

  void _clearRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  @override
  Widget build(BuildContext context) {
    _clearRecognizers();
    final text = _htmlToText(widget.content);
    final spans = <InlineSpan>[];
    final linkPattern = RegExp(r'https?://[^\s<>"“”]+', caseSensitive: false);
    var cursor = 0;
    for (final match in linkPattern.allMatches(text)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, match.start)));
      }
      final rawUrl = match.group(0)!;
      final url = rawUrl.replaceFirst(RegExp(r'[),.，。；;】）]+$'), '');
      final recognizer = TapGestureRecognizer()..onTap = () => _openLink(url);
      _recognizers.add(recognizer);
      spans.add(
        TextSpan(
          text: url,
          style: const TextStyle(
            color: HeiyaoColors.primary,
            decoration: TextDecoration.underline,
          ),
          recognizer: recognizer,
        ),
      );
      if (rawUrl.length > url.length) {
        spans.add(TextSpan(text: rawUrl.substring(url.length)));
      }
      cursor = match.end;
    }
    if (cursor < text.length) spans.add(TextSpan(text: text.substring(cursor)));
    if (spans.isEmpty) spans.add(const TextSpan(text: '暂无正文'));
    return SelectableText.rich(
      TextSpan(
        style: const TextStyle(
          color: HeiyaoColors.text,
          fontSize: 12,
          height: 1.6,
        ),
        children: spans,
      ),
    );
  }

  Future<void> _openLink(String value) async {
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasScheme) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      // Keep the notice readable if the system browser cannot be opened.
    }
  }
}

String _htmlToText(String html) {
  var text = html.replaceAllMapped(
    RegExp(
      r'''<a\b[^>]*href\s*=\s*["']([^"']+)["'][^>]*>(.*?)</a>''',
      caseSensitive: false,
      dotAll: true,
    ),
    (match) => '${match.group(2)} ${match.group(1)}',
  );
  text = text
      .replaceAll(RegExp(r'<\s*br\b[^>]*>', caseSensitive: false), '\n')
      .replaceAll(
        RegExp(r'</\s*(?:p|li|div|h[1-6])\s*>', caseSensitive: false),
        '\n\n',
      )
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&#160;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll(RegExp(r'[ \t]+\n'), '\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
  return text;
}

String _formatDate(DateTime? date) {
  if (date == null) return '发布时间未知';
  final value = date.toLocal();
  return '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')} ${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
}
