import 'package:flutter/material.dart';

import '../../core/documentation/documentation.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/desktop_metrics.dart';
import '../../l10n/app_strings.dart';
import '../common/widgets.dart';
import 'documentation_example.dart';

typedef CopyDocumentationText = void Function(String text, String confirmation);

class DocumentationArticle extends StatefulWidget {
  const DocumentationArticle({
    super.key,
    required this.document,
    required this.article,
    required this.onSelect,
    required this.onCopy,
    this.onOpenExample,
  });

  final Documentation document;
  final DocArticle article;
  final ValueChanged<String> onSelect;
  final CopyDocumentationText onCopy;
  final VoidCallback? onOpenExample;

  @override
  State<DocumentationArticle> createState() => _DocumentationArticleState();
}

class _DocumentationArticleState extends State<DocumentationArticle> {
  final _scroll = ScrollController(keepScrollOffset: false);
  final _viewport = GlobalKey();
  final _active = ValueNotifier(0);
  late final _anchors = [for (final _ in widget.article.sections) GlobalKey()];

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_trackSection);
  }

  @override
  void didUpdateWidget(DocumentationArticle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.article != oldWidget.article) {
      _anchors
        ..clear()
        ..addAll(widget.article.sections.map((_) => GlobalKey()));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _trackSection();
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    _active.dispose();
    super.dispose();
  }

  void _trackSection() {
    final viewport = _viewport.currentContext?.findRenderObject() as RenderBox?;
    if (viewport == null || !viewport.hasSize || !_scroll.hasClients) return;
    if (_scroll.position.extentAfter < 1 && _scroll.offset > 0) {
      _active.value = _anchors.length - 1;
      return;
    }
    var current = 0;
    for (final (i, key) in _anchors.indexed) {
      final section = key.currentContext?.findRenderObject() as RenderBox?;
      if (section == null ||
          !section.hasSize ||
          section.localToGlobal(Offset.zero, ancestor: viewport).dy > 48) {
        break;
      }
      current = i;
    }
    _active.value = current;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= 860;
      final inset = constraints.maxWidth < 540 ? 20.0 : 36.0;
      final article = widget.article;
      final theme = Theme.of(context).textTheme;
      final l = context.l10n;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: SingleChildScrollView(
              key: _viewport,
              controller: _scroll,
              padding: EdgeInsets.fromLTRB(inset, 28, inset, 48),
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: SelectionArea(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          article.group,
                          style: theme.bodySmall?.copyWith(
                            color: context.palette.mutedText,
                          ),
                        ),
                        const SizedBox(height: DesktopMetrics.gap),
                        Semantics(
                          header: true,
                          child: Text(
                            article.title,
                            key: const ValueKey('documentation title'),
                            style: theme.titleLarge?.copyWith(
                              fontSize: wide ? 32 : 27,
                              height: 1.23,
                            ),
                          ),
                        ),
                        const SizedBox(height: DesktopMetrics.inset),
                        _RichLine(
                          article.summary,
                          style: theme.bodyMedium?.copyWith(
                            fontSize: 16,
                            height: 1.55,
                          ),
                        ),
                        if (article.id == 'quick-start') ...[
                          const SizedBox(height: DesktopMetrics.page),
                          SelectionContainer.disabled(
                            child: DocumentationExample(
                              onOpen: widget.onOpenExample,
                            ),
                          ),
                        ],
                        for (final (index, section)
                            in article.sections.indexed) ...[
                          const SizedBox(height: 30),
                          Semantics(
                            key: _anchors[index],
                            header: true,
                            child: Text(
                              section.title,
                              style: theme.titleMedium,
                            ),
                          ),
                          for (final block in section.blocks)
                            Padding(
                              padding: const EdgeInsets.only(top: 14),
                              child: _Block(
                                block: block,
                                onCopy: widget.onCopy,
                              ),
                            ),
                        ],
                        if (article.related.isNotEmpty) ...[
                          const SizedBox(height: 28),
                          Text(l.docsReadNext, style: theme.titleSmall),
                          const SizedBox(height: DesktopMetrics.gap),
                          SelectionContainer.disabled(
                            child: Wrap(
                              spacing: 4,
                              runSpacing: 4,
                              children: [
                                for (final id in article.related)
                                  TextButton.icon(
                                    key: ValueKey('related $id'),
                                    onPressed: () => widget.onSelect(id),
                                    icon: const Icon(
                                      AppIcons.arrowUpRight,
                                      size: DesktopMetrics.smallIcon,
                                    ),
                                    label: Text(
                                      widget.document.byId[id]!.title,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                        const Divider(height: 36),
                        SelectionContainer.disabled(child: _pagination()),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (wide) _outline(),
        ],
      );
    },
  );

  Widget _outline() => SizedBox(
    width: 228,
    child: SingleChildScrollView(
      primary: false,
      padding: const EdgeInsets.fromLTRB(0, 28, 16, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
            child: Text(
              context.l10n.docsOnPage,
              style: DesktopMetrics.actionLabel,
            ),
          ),
          ValueListenableBuilder(
            valueListenable: _active,
            builder: (context, active, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, section) in widget.article.sections.indexed)
                  DesktopHoverTile(
                    key: ValueKey('section $index'),
                    label: section.title,
                    onTap: () {
                      final anchor = _anchors[index].currentContext;
                      if (anchor != null) {
                        Scrollable.ensureVisible(
                          anchor,
                          alignment: .04,
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 200),
                          curve: Curves.easeOut,
                        );
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      child: Text(
                        section.title,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontWeight: index == active
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: index == active
                              ? context.palette.text
                              : context.palette.mutedText,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget _pagination() {
    final topics = widget.document.articles;
    final index = topics.indexOf(widget.article);
    final l = context.l10n;
    Widget link(int delta) {
      final i = index + delta;
      if (i < 0 || i >= topics.length) return const SizedBox.shrink();
      final next = delta > 0;
      final title = topics[i].title;
      final label = next ? l.docsNext : l.docsPrevious;
      return DesktopHoverTile(
        key: ValueKey(next ? 'next article' : 'previous article'),
        label: '$label · $title',
        onTap: () => widget.onSelect(topics[i].id),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          child: Row(
            children: [
              if (!next)
                const Icon(AppIcons.caretLeft, size: DesktopMetrics.smallIcon),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Column(
                    crossAxisAlignment: next
                        ? CrossAxisAlignment.end
                        : CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        textAlign: next ? TextAlign.end : TextAlign.start,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: context.palette.mutedText),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        title,
                        textAlign: next ? TextAlign.end : TextAlign.start,
                        style: DesktopMetrics.actionLabel,
                      ),
                    ],
                  ),
                ),
              ),
              if (next)
                const Icon(AppIcons.caretRight, size: DesktopMetrics.smallIcon),
            ],
          ),
        ),
      );
    }

    return Row(
      children: [
        Expanded(child: link(-1)),
        const SizedBox(width: 12),
        Expanded(child: link(1)),
      ],
    );
  }
}

class _Block extends StatelessWidget {
  const _Block({required this.block, required this.onCopy});
  final DocBlock block;
  final CopyDocumentationText onCopy;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final palette = context.palette;
    final text = block.lines.first;
    switch (block.type) {
      case DocBlockType.paragraph:
        return _RichLine(text);
      case DocBlockType.code:
        return DesktopPane(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    text,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: DesktopMetrics.secondary,
                      height: 1.55,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(6),
                child: DesktopIconButton(
                  icon: AppIcons.copy,
                  tooltip: l.workspaceCopy,
                  onPressed: () => onCopy(text, l.docsCodeCopied),
                ),
              ),
            ],
          ),
        );
      case DocBlockType.warning:
      case DocBlockType.note:
        final warning = block.type == DocBlockType.warning;
        return DesktopPane(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    warning ? AppIcons.warning : AppIcons.info,
                    size: DesktopMetrics.icon,
                    color: palette.mutedText,
                    semanticLabel: warning ? l.docsWarning : l.docsNote,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: _RichLine(text)),
              ],
            ),
          ),
        );
      case DocBlockType.steps:
      case DocBlockType.list:
        final steps = block.type == DocBlockType.steps;
        return Column(
          children: [
            for (final (i, line) in block.lines.indexed)
              Padding(
                padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      alignment: Alignment.center,
                      width: steps ? 24 : 14,
                      height: 24,
                      decoration: steps
                          ? BoxDecoration(
                              shape: BoxShape.circle,
                              color: palette.hover,
                            )
                          : null,
                      child: steps
                          ? Text(
                              '${i + 1}',
                              style: Theme.of(context).textTheme.bodySmall,
                            )
                          : Icon(
                              AppIcons.circleFilled,
                              size: 5,
                              color: palette.mutedText,
                            ),
                    ),
                    const SizedBox(width: DesktopMetrics.inset),
                    Expanded(child: _RichLine(line)),
                  ],
                ),
              ),
          ],
        );
    }
  }
}

/// Deliberately small inline grammar shared with the static website. Text is
/// selectable, including snippets. Remote strings never become links or HTML.
class _RichLine extends StatelessWidget {
  const _RichLine(this.text, {this.style});
  final String text;
  final TextStyle? style;
  static final _inline = RegExp(r'`([^`\n]+)`|\*\*([^*\n]+)\*\*');

  @override
  Widget build(BuildContext context) {
    final spans = <InlineSpan>[];
    var pos = 0;
    for (final match in _inline.allMatches(text)) {
      if (pos != match.start) {
        spans.add(TextSpan(text: text.substring(pos, match.start)));
      }
      spans.add(
        TextSpan(
          text: match[1] ?? match[2],
          style: match[1] == null
              ? const TextStyle(fontWeight: FontWeight.w600)
              : TextStyle(
                  fontFamily: 'monospace',
                  fontSize: DesktopMetrics.body,
                  backgroundColor: context.palette.hover,
                ),
        ),
      );
      pos = match.end;
    }
    if (pos != text.length) spans.add(TextSpan(text: text.substring(pos)));
    return Text.rich(
      TextSpan(children: spans),
      style: style ?? const TextStyle(fontSize: 15, height: 1.6),
    );
  }
}
