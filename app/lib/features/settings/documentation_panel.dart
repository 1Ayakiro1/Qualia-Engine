import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/documentation/documentation.dart';
import '../../core/documentation/documentation_repository.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/desktop_metrics.dart';
import '../../l10n/app_strings.dart';
import '../common/widgets.dart';
import 'documentation_article.dart';

/// A settings page with its own navigation, so that the user never has to
/// navigate two sidebars or give a remote page access to the desktop shell.
class DocumentationPanel extends StatefulWidget {
  const DocumentationPanel({
    super.key,
    required this.language,
    required this.online,
    required this.onSettings,
    required this.onPrivacy,
    this.onBack,
    this.onOpenExample,
    this.initialArticle,
    this.initialSearch = '',
    this.onArticleChanged,
    this.repository,
  });

  final String language;
  final bool online;
  final VoidCallback onSettings, onPrivacy;
  final VoidCallback? onBack, onOpenExample;
  final String? initialArticle;
  final String initialSearch;
  final ValueChanged<String>? onArticleChanged;
  final DocumentationRepository? repository;

  @override
  State<DocumentationPanel> createState() => _DocumentationPanelState();
}

class _DocumentationPanelState extends State<DocumentationPanel> {
  late final _repository = widget.repository ?? DocumentationRepository();
  late final _search = TextEditingController(text: widget.initialSearch);
  final _focus = FocusNode();
  final _contents = ScrollController();
  final _selectedKey = GlobalKey();
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  Documentation? _document;
  late String? _id = widget.initialArticle;
  late bool _showContents = widget.initialSearch.isNotEmpty;
  bool _busy = true, _failed = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(DocumentationPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.language != oldWidget.language ||
        widget.online != oldWidget.online) {
      if (widget.language != oldWidget.language) {
        _document = null;
        _search.clear();
      }
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _repository.cancel();
    _contents.dispose();
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _load({bool manual = false}) async {
    final generation = ++_generation;
    _repository.cancel();
    setState(() {
      _busy = true;
      _failed = false;
    });
    if (_document == null) {
      try {
        final local = await _repository.local(widget.language);
        if (!mounted || generation != _generation) return;
        _display(local);
      } catch (_) {
        // A damaged installation can recover from a verified website copy.
      }
    }
    if (!mounted || generation != _generation) return;
    if (widget.online) {
      try {
        final latest = await _repository.refresh(widget.language);
        if (!mounted || generation != _generation) return;
        _display(latest);
        if (manual) _message(context.l10n.docsUpdated);
      } catch (_) {
        if (!mounted || generation != _generation) return;
        _failed = true;
        if (manual && _document != null) {
          _message(context.l10n.docsUpdateFailed);
        }
      }
    }
    setState(() => _busy = false);
  }

  void _display(Documentation document) {
    final first = _document == null;
    setState(() {
      _document = document;
      if (first && _search.text.isNotEmpty) {
        _id = document.search(_search.text).firstOrNull?.id;
      }
      if (!document.byId.containsKey(_id)) _id = document.articles.first.id;
    });
    if (first) _revealSelection();
  }

  void _revealSelection() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final item = _selectedKey.currentContext;
      if (item == null) return;
      Scrollable.ensureVisible(
        item,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
      Scrollable.ensureVisible(
        item,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
    });
  }

  void _select(String id) {
    _focus.unfocus();
    _search.clear();
    setState(() {
      _showContents = false;
      _id = id;
    });
    widget.onArticleChanged?.call(id);
    _revealSelection();
  }

  void _find() {
    setState(() => _showContents = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focus.requestFocus();
      _search.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _search.text.length,
      );
    });
  }

  void _filter(String value) {
    if (_contents.hasClients) _contents.jumpTo(0);
    setState(() {});
    if (value.trim().isEmpty) _revealSelection();
  }

  void _message(String text) {
    _messenger.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(seconds: 2)),
      );
  }

  Future<void> _copy(String text, String confirmation) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) _message(confirmation);
    } catch (_) {
      if (mounted) _message(context.l10n.docsCopyFailed);
    }
  }

  Future<void> _launch() async {
    try {
      if (await _repository.openArticle(_document!, _id!)) return;
    } catch (_) {
      // An unavailable handler or revoked permission keeps the reader open.
    }
    if (mounted) _message(context.l10n.docsLaunchFailed);
  }

  @override
  Widget build(BuildContext context) {
    final document = _document;
    return ScaffoldMessenger(
      key: _messenger,
      child: Scaffold(
        body: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final compact = width < 720;
            final indexOnly = compact && _showContents;
            return CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.keyF, control: true):
                    _find,
                const SingleActivator(LogicalKeyboardKey.keyF, meta: true):
                    _find,
                const SingleActivator(LogicalKeyboardKey.escape): () {
                  if (_search.text.isNotEmpty) {
                    _search.clear();
                    _filter('');
                  } else if (indexOnly) {
                    setState(() => _showContents = false);
                  } else {
                    widget.onSettings();
                  }
                },
              },
              child: Focus(
                autofocus: true,
                skipTraversal: true,
                child: Column(
                  children: [
                    _toolbar(width, compact),
                    const Divider(height: 1),
                    Expanded(
                      child: document == null
                          ? _empty()
                          : Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (!compact || indexOnly)
                                  SizedBox(
                                    width: indexOnly
                                        ? width
                                        : width < 920
                                        ? 238
                                        : 276,
                                    child: _index(document),
                                  ),
                                if (!compact) const VerticalDivider(width: 1),
                                if (!indexOnly)
                                  Expanded(
                                    child: DocumentationArticle(
                                      key: ValueKey(
                                        'article ${document.locale} $_id',
                                      ),
                                      document: document,
                                      article: document.byId[_id]!,
                                      onSelect: _select,
                                      onCopy: _copy,
                                      onOpenExample: widget.onOpenExample,
                                    ),
                                  ),
                              ],
                            ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  // Reserve the offline status during refresh so a failed update cannot push
  // the toolbar past the window edge or move the navigation controls.
  bool _fitsToolbarLabels(double width) {
    if (width < 860) return false;
    final l = context.l10n;
    final labels = [
      if (widget.onBack != null) l.textBackToApp370,
      l.textSettings58,
      l.docsOffline,
    ];
    final textWidth = TextPainter.computeWidth(
      text: TextSpan(
        text: [...labels, l.textDocumentation95].join(' '),
        style: DefaultTextStyle.of(context).style
            .merge(DesktopMetrics.actionLabel),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    final buttonInsets =
        DesktopMetrics.controlPadding.horizontal +
        DesktopMetrics.icon +
        DesktopMetrics.gap;
    final fixedWidth =
        (widget.onBack == null ? 2 : 3) * DesktopMetrics.inset +
        DesktopMetrics.smallIcon +
        DesktopMetrics.gap +
        (widget.online ? 3 : 1) * DesktopMetrics.control;
    return textWidth + labels.length * buttonInsets + fixedWidth <= width;
  }

  Widget _toolbar(double width, bool compact) {
    final l = context.l10n;
    final document = _document;
    final expanded = _fitsToolbarLabels(width);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: DesktopMetrics.inset,
        vertical: DesktopMetrics.gap,
      ),
      child: Row(
        children: [
          if (widget.onBack != null) ...[
            DesktopIconButton(
              icon: AppIcons.arrowBack,
              label: expanded ? l.textBackToApp370 : null,
              tooltip: l.textBackToApp370,
              onPressed: widget.onBack,
            ),
            if (expanded) const SizedBox(width: DesktopMetrics.inset),
          ],
          DesktopIconButton(
            icon: AppIcons.settings,
            tooltip: l.textSettings58,
            label: expanded ? l.textSettings58 : null,
            onPressed: widget.onSettings,
          ),
          if (compact && document != null)
            DesktopIconButton(
              icon: _showContents ? AppIcons.close : AppIcons.sidebar,
              tooltip: l.docsContents,
              active: _showContents,
              onPressed: () {
                setState(() => _showContents = !_showContents);
                if (_showContents) _revealSelection();
              },
            )
          else
            const Icon(AppIcons.caretRight, size: DesktopMetrics.smallIcon),
          const SizedBox(width: DesktopMetrics.gap),
          Expanded(
            child: Text(
              compact && _showContents ? l.docsContents : l.textDocumentation95,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DesktopMetrics.actionLabel,
            ),
          ),
          if (!widget.online)
            DesktopIconButton(
              icon: AppIcons.cloudOffline,
              tooltip: l.docsOfflineHelp,
              label: width >= 720 ? l.docsOffline : null,
              onPressed: widget.onPrivacy,
            )
          else ...[
            if (_failed && document != null)
              DesktopIconButton(
                icon: AppIcons.cloudOffline,
                label: expanded ? l.docsOffline : null,
                tooltip: l.docsUpdateFailed,
                onPressed: () => _load(manual: true),
              ),
            DesktopIconButton(
              icon: AppIcons.refresh,
              tooltip: _busy ? l.docsLoading : l.docsRefresh,
              customIcon: _busy
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : null,
              onPressed: _busy ? null : () => _load(manual: true),
            ),
            if (document != null)
              DesktopIconButton(
                icon: AppIcons.externalLink,
                tooltip: l.docsOpenOnSite,
                onPressed: _launch,
              ),
          ],
          if (document != null)
            DesktopIconButton(
              icon: AppIcons.copy,
              tooltip: l.textCopyLink213,
              onPressed: () =>
                  _copy(document.articleUrl(_id!).toString(), l.docsLinkCopied),
            ),
        ],
      ),
    );
  }

  Widget _empty() => Center(
    child: _busy
        ? const CircularProgressIndicator()
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(context.l10n.docsUnavailable),
              TextButton(
                onPressed: () => _load(manual: true),
                child: Text(context.l10n.textRetry12),
              ),
            ],
          ),
  );

  Widget _index(Documentation document) {
    final l = context.l10n;
    final results = document.search(_search.text);
    final filtered = _search.text.trim().isNotEmpty;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
          child: TextField(
            key: const ValueKey('documentation search'),
            controller: _search,
            focusNode: _focus,
            onChanged: _filter,
            onSubmitted: (_) {
              if (results.isNotEmpty) _select(results.first.id);
            },
            style: Theme.of(context).textTheme.bodySmall,
            decoration: InputDecoration(
              fillColor: context.palette.searchField,
              hintText: l.docsSearch,
              isDense: true,
              prefixIcon: const Icon(
                AppIcons.search,
                size: DesktopMetrics.icon,
              ),
              prefixIconConstraints: const BoxConstraints.tightFor(
                width: 36,
                height: 36,
              ),
              suffixIconConstraints: const BoxConstraints.tightFor(
                width: 32,
                height: 32,
              ),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : DesktopIconButton(
                      icon: AppIcons.close,
                      tooltip: l.textClearSearch455,
                      onPressed: () {
                        _search.clear();
                        _filter('');
                        _focus.requestFocus();
                      },
                    ),
            ),
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            controller: _contents,
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (results.isEmpty) ...[
                  const SizedBox(height: DesktopMetrics.section),
                  Text(l.docsNothingFound, style: DesktopMetrics.actionLabel),
                  const SizedBox(height: DesktopMetrics.gap),
                  Text(
                    l.docsTrySearch,
                    style: TextStyle(color: context.palette.mutedText),
                  ),
                ],
                for (final (index, article) in results.indexed) ...[
                  if (!filtered &&
                      (index == 0 || results[index - 1].group != article.group))
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 16, 10, 6),
                      child: Text(
                        article.group,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: context.palette.mutedText,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  KeyedSubtree(
                    key: article.id == _id ? _selectedKey : null,
                    child: DesktopHoverTile(
                      key: ValueKey('topic ${article.id}'),
                      label: article.title,
                      onTap: () => _select(article.id),
                      selected: article.id == _id,
                      selectedColor: context.palette.hover,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              AppIcons.resolve(
                                _icon(article.id),
                                active: article.id == _id,
                              ),
                              size: DesktopMetrics.icon,
                              color: article.id == _id
                                  ? context.palette.text
                                  : context.palette.mutedText,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                article.title,
                                style: article.id == _id
                                    ? DesktopMetrics.actionLabel
                                    : null,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  static IconData _icon(String id) => switch (id) {
    'quick-start' => AppIcons.play,
    'workspaces' => AppIcons.folders,
    'import-export' => AppIcons.fileOpen,
    'canvas' => AppIcons.workflow,
    'logic' => AppIcons.branch,
    'scripts' => AppIcons.code,
    'modules' => AppIcons.package,
    'headset' => AppIcons.brain,
    'calibration' => AppIcons.sliders,
    'sessions' => AppIcons.waveform,
    'shortcuts' => AppIcons.cursor,
    'privacy' => AppIcons.shieldCheck,
    'troubleshooting' => AppIcons.info,
    'module-sdk' => AppIcons.terminal,
    _ => AppIcons.book,
  };
}
