import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_icons.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/desktop_metrics.dart';
import '../../l10n/app_strings.dart';
import '../common/navigation_bindings.dart';
import '../common/widgets.dart';
import 'navigation_shortcuts.dart';

String _conflictLabel(BuildContext context, NavigationAction owner) {
  final command = navigationShortcutGroups.values
      .expand((group) => group)
      .firstWhere((shortcut) => shortcut.action == owner);
  return context.l10n.navigationInUse(command.label(context.l10n));
}

class KeyboardShortcutsPanel extends StatefulWidget {
  const KeyboardShortcutsPanel({super.key, this.compact = false, this.onClose});
  final bool compact;
  final VoidCallback? onClose;

  @override
  State<KeyboardShortcutsPanel> createState() => _KeyboardShortcutsPanelState();
}

class _KeyboardShortcutsPanelState extends State<KeyboardShortcutsPanel> {
  final _bindings = NavigationBindings.instance;
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final _scroll = ScrollController();
  final _collapsed = <String>{};
  bool _modifiedOnly = false;

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _filter() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _collapsed.clear());
  }

  Future<void> _edit(NavigationShortcut shortcut) async {
    final chord = await showDialog<NavigationChord>(
      context: context,
      builder: (_) => _CaptureDialog(shortcut: shortcut),
    );
    if (chord != null) await _bindings.setBinding(shortcut.action, chord);
  }

  Future<void> _resetAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.navigationResetQuestion),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.textCancel198),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.navigationReset),
          ),
        ],
      ),
    );
    if (confirmed == true) await _bindings.reset();
  }

  Widget _filters(BuildContext context, NavigationShortcut? singleMatch) {
    final l = context.l10n;
    final field = TextField(
      key: const ValueKey('shortcut search'),
      controller: _search,
      focusNode: _searchFocus,
      autofocus: widget.onClose != null,
      onSubmitted: singleMatch == null ? null : (_) => _edit(singleMatch),
      onChanged: (_) => _filter(),
      style: const TextStyle(fontSize: DesktopMetrics.body),
      decoration: InputDecoration(
        hintText: l.navigationSearch,
        prefixIcon: const Icon(AppIcons.search, size: DesktopMetrics.icon),
        isDense: true,
        suffixIcon: _search.text.isEmpty
            ? null
            : DesktopIconButton(
                icon: AppIcons.close,
                tooltip: l.textClearSearch455,
                onPressed: () {
                  _search.clear();
                  _filter();
                },
              ),
      ),
    );
    final modified = Semantics(
      toggled: _modifiedOnly,
      child: DesktopHoverTile(
        key: const ValueKey('modified shortcuts'),
        selected: _modifiedOnly,
        selectedColor: context.palette.hover,
        label: l.navigationChanged,
        onTap: () {
          _modifiedOnly = !_modifiedOnly;
          _filter();
        },
        child: Padding(
          padding: DesktopMetrics.controlPadding,
          child: SizedBox(
            height: DesktopMetrics.control,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _modifiedOnly ? AppIcons.check : AppIcons.square,
                  size: DesktopMetrics.smallIcon,
                ),
                const SizedBox(width: DesktopMetrics.gap),
                Text(
                  l.navigationChanged,
                  style: const TextStyle(fontSize: DesktopMetrics.secondary),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return LayoutBuilder(
      builder: (_, bounds) => bounds.maxWidth < 480
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [field, modified],
            )
          : Row(
              children: [
                Expanded(child: field),
                const SizedBox(width: DesktopMetrics.gap),
                modified,
              ],
            ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _bindings,
    builder: (context, _) {
      final l = context.l10n;
      final query = _search.text.trim().toLowerCase();
      final keys = query.replaceAll(RegExp(r'\s+'), '');
      final sections = <Widget>[];
      final results = <NavigationShortcut>[];
      for (final group in navigationShortcutGroups.entries) {
        final title = switch (group.key) {
          'workspace' => l.textWORKSPACE356,
          'interface' => l.textINTERFACE357,
          'menus' => l.navigationMenus,
          _ => l.navigationModules,
        };
        final matches = group.value.where((item) {
          if (_modifiedOnly && !_bindings.isModified(item.action)) return false;
          return query.isEmpty ||
              title.toLowerCase().contains(query) ||
              item.label(l).toLowerCase().contains(query) ||
              _bindings
                  .chords(item.action)
                  .any(
                    (chord) => chord.label
                        .toLowerCase()
                        .replaceAll(' ', '')
                        .contains(keys),
                  );
        }).toList();
        if (matches.isEmpty) continue;
        results.addAll(matches);
        sections.add(
          ExplorerDisclosureSection(
            key: ValueKey(group.key),
            title: title.toUpperCase(),
            expanded: !_collapsed.contains(group.key),
            onToggle: () => setState(() {
              if (!_collapsed.remove(group.key)) _collapsed.add(group.key);
            }),
            contentPadding: const EdgeInsets.only(bottom: DesktopMetrics.gap),
            showDivider: false,
            children: [
              for (final shortcut in matches)
                _ShortcutRow(
                  key: ValueKey('navigation shortcut ${shortcut.id}'),
                  shortcut: shortcut,
                  onEdit: () => _edit(shortcut),
                ),
            ],
          ),
        );
      }
      final changed = NavigationAction.values.any(_bindings.isModified);
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
            _searchFocus.requestFocus();
            _search.selection = TextSelection(
              baseOffset: 0,
              extentOffset: _search.text.length,
            );
          },
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!widget.compact) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.onClose == null
                          ? l.navigationTitle
                          : l.textKeyboardShortcuts358,
                      style: TextStyle(
                        color: context.palette.text,
                        fontSize: DesktopMetrics.heading,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (widget.onClose != null)
                    DesktopIconButton(
                      onPressed: widget.onClose,
                      icon: AppIcons.close,
                      tooltip: l.textClose110,
                    ),
                ],
              ),
              const SizedBox(height: DesktopMetrics.inset),
            ],
            _filters(context, results.length == 1 ? results.single : null),
            const SizedBox(height: DesktopMetrics.gap),
            Expanded(
              child: sections.isEmpty
                  ? Center(
                      child: Text(
                        _modifiedOnly && !changed
                            ? l.navigationNoChanges
                            : l.navigationNoResults,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: context.palette.mutedText),
                      ),
                    )
                  : SingleChildScrollView(
                      controller: _scroll,
                      key: const ValueKey('navigation shortcuts scroll'),
                      padding: const EdgeInsets.only(
                        right: DesktopMetrics.tight,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: sections,
                      ),
                    ),
            ),
            Divider(
              height: DesktopMetrics.section,
              color: context.palette.hover,
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    l.navigationEditableHint,
                    style: TextStyle(
                      color: context.palette.mutedText,
                      fontSize: DesktopMetrics.secondary,
                    ),
                  ),
                ),
                if (changed)
                  DesktopIconButton(
                    key: const ValueKey('navigation reset'),
                    icon: AppIcons.reset,
                    label: l.navigationReset,
                    tooltip: l.navigationReset,
                    onPressed: _resetAll,
                  ),
              ],
            ),
          ],
        ),
      );
    },
  );
}

class _ShortcutRow extends StatelessWidget {
  const _ShortcutRow({super.key, required this.shortcut, required this.onEdit});
  final NavigationShortcut shortcut;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final bindings = NavigationBindings.instance;
    final action = shortcut.action;
    final modified = bindings.isModified(action);
    final conflict = modified ? bindings.resetConflict(action) : null;
    final title = shortcut.label(l);
    final defaults = NavigationBindings.defaults[action]!
        .map((chord) => chord.label)
        .join(' / ');
    return Row(
      children: [
        Expanded(
          child: DesktopHoverTile(
            key: ValueKey('edit navigation ${shortcut.id}'),
            label: '${l.textEditShortcuts359}: $title, ${shortcut.keys(l)}',
            onTap: onEdit,
            child: Container(
              constraints: const BoxConstraints(minHeight: DesktopMetrics.rail),
              padding: const EdgeInsets.symmetric(
                horizontal: DesktopMetrics.inset,
                vertical: DesktopMetrics.tight,
              ),
              child: LayoutBuilder(
                builder: (context, bounds) {
                  final name = Text(
                    title,
                    style: const TextStyle(fontSize: DesktopMetrics.body),
                  );
                  final chords = Wrap(
                    spacing: DesktopMetrics.tight,
                    runSpacing: DesktopMetrics.tight,
                    alignment: bounds.maxWidth < 370
                        ? WrapAlignment.start
                        : WrapAlignment.end,
                    children: [
                      for (final chord in bindings.chords(action))
                        _ChordLabel(chord.label),
                    ],
                  );
                  if (bounds.maxWidth < 370) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        name,
                        const SizedBox(height: DesktopMetrics.tight),
                        chords,
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: name),
                      const SizedBox(width: DesktopMetrics.inset),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: bounds.maxWidth * .48,
                        ),
                        child: chords,
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
        if (modified)
          DesktopIconButton(
            key: ValueKey('reset navigation ${shortcut.id}'),
            icon: AppIcons.reset,
            size: DesktopMetrics.compact,
            iconSize: DesktopMetrics.smallIcon,
            tooltip: conflict == null
                ? '${l.navigationRestore}: $defaults'
                : '$defaults: ${_conflictLabel(context, conflict)}',
            onPressed: conflict == null
                ? () => bindings.resetBinding(action)
                : null,
          )
        else
          const SizedBox(width: DesktopMetrics.compact),
      ],
    );
  }
}

class _ChordLabel extends StatelessWidget {
  const _ChordLabel(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(
      horizontal: DesktopMetrics.gap,
      vertical: DesktopMetrics.tight,
    ),
    decoration: BoxDecoration(
      color: context.palette.background,
      border: Border.all(color: context.palette.hover),
      borderRadius: DesktopMetrics.controlRadius,
    ),
    child: Text(
      label,
      style: TextStyle(
        color: context.palette.text,
        fontSize: DesktopMetrics.secondary,
        fontWeight: FontWeight.w500,
      ),
    ),
  );
}

class _CaptureDialog extends StatefulWidget {
  const _CaptureDialog({required this.shortcut});
  final NavigationShortcut shortcut;
  @override
  State<_CaptureDialog> createState() => _CaptureDialogState();
}

class _CaptureDialogState extends State<_CaptureDialog> {
  NavigationChord? _chord;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final conflict = _chord == null
        ? null
        : NavigationBindings.instance.conflict(widget.shortcut.action, _chord!);
    final canSave = _chord != null && conflict == null;
    return Focus(
      autofocus: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.handled;
        if (event.logicalKey == LogicalKeyboardKey.escape) {
          Navigator.pop(context);
        } else if (event.logicalKey == LogicalKeyboardKey.enter &&
            HardwareKeyboard.instance.isControlPressed &&
            _chord != null) {
          if (canSave) Navigator.pop(context, _chord);
        } else {
          final chord = NavigationChord.fromEvent(event);
          if (chord != null) setState(() => _chord = chord);
        }
        return KeyEventResult.handled;
      },
      child: AlertDialog(
        scrollable: true,
        title: Text(
          widget.shortcut.label(l),
          style: const TextStyle(
            fontSize: DesktopMetrics.heading,
            fontWeight: FontWeight.w600,
          ),
        ),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l.textPressKeys360),
              const SizedBox(height: DesktopMetrics.section),
              _ChordLabel(
                _chord?.label ?? widget.shortcut.keys(l),
                key: const ValueKey('navigation captured chord'),
              ),
              const SizedBox(height: DesktopMetrics.section),
              Semantics(
                liveRegion: true,
                child: Text(
                  conflict == null
                      ? l.navigationCaptureHint
                      : _conflictLabel(context, conflict),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: DesktopMetrics.secondary,
                    color: conflict == null
                        ? context.palette.mutedText
                        : context.palette.text,
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.textCancel198),
          ),
          FilledButton(
            onPressed: canSave ? () => Navigator.pop(context, _chord) : null,
            child: Text(l.workspacePortSave),
          ),
        ],
      ),
    );
  }
}
