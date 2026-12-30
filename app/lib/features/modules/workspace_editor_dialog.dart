import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_icons.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/desktop_metrics.dart';
import '../../core/workspace/workspace_project.dart';
import '../../l10n/app_strings.dart';
import '../common/widgets.dart';

/// Shared by the standalone command and the manager's in-place editor.
class WorkspaceEditorDialog extends StatefulWidget {
  const WorkspaceEditorDialog({
    super.key,
    this.project,
    this.naming = false,
    required this.onSave,
    required this.onCancel,
  });

  final WorkspaceProject? project;
  final bool naming;
  final void Function(String name, String description) onSave;
  final VoidCallback onCancel;

  @override
  State<WorkspaceEditorDialog> createState() => _WorkspaceEditorDialogState();
}

class _WorkspaceEditorDialogState extends State<WorkspaceEditorDialog> {
  late final _name = TextEditingController(
    text: widget.naming ? '' : widget.project?.name,
  );
  late final _description = TextEditingController(
    text: widget.project?.description,
  );

  bool get _canSave =>
      _name.text.trim().isNotEmpty &&
      _name.text.length <= WorkspaceProject.maxNameLength &&
      _description.text.length <= WorkspaceProject.maxDescriptionLength;

  void _submit() {
    if (_canSave) widget.onSave(_name.text.trim(), _description.text.trim());
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final create = widget.project == null && !widget.naming;
    final title = widget.naming
        ? l.workspaceSave
        : create
        ? l.workspaceCreate
        : l.workspaceEdit;
    return Dialog(
      insetPadding: const EdgeInsets.all(DesktopMetrics.section),
      child: SizedBox(
        width: 488,
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.enter, control: true):
                _submit,
            const SingleActivator(LogicalKeyboardKey.enter, meta: true):
                _submit,
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 16, 16, 12),
                child: Row(
                  children: [
                    Icon(
                      create ? AppIcons.folders : AppIcons.pencil,
                      size: DesktopMetrics.railIcon,
                      color: context.palette.mutedText,
                    ),
                    const SizedBox(width: DesktopMetrics.inset),
                    Expanded(
                      child: Semantics(
                        header: true,
                        namesRoute: true,
                        child: Text(
                          title,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    ),
                    DesktopIconButton(
                      icon: AppIcons.close,
                      tooltip: l.textClose110,
                      onPressed: widget.onCancel,
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: DesktopMetrics.page,
                    vertical: DesktopMetrics.tight,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _WorkspaceField(
                        controller: _name,
                        label: l.workspaceProjectName,
                        hint: l.workspaceNameHint,
                        limit: WorkspaceProject.maxNameLength,
                        onSubmit: _submit,
                      ),
                      const SizedBox(height: DesktopMetrics.section),
                      _WorkspaceField(
                        controller: _description,
                        label: l.workspaceProjectDescription,
                        hint: l.workspaceDescriptionHint,
                        limit: WorkspaceProject.maxDescriptionLength,
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: DesktopMetrics.gap,
                  runSpacing: DesktopMetrics.gap,
                  children: [
                    TextButton(
                      onPressed: widget.onCancel,
                      child: Text(l.textCancel198),
                    ),
                    ListenableBuilder(
                      listenable: Listenable.merge([_name, _description]),
                      builder: (context, _) => FilledButton(
                        onPressed: _canSave ? _submit : null,
                        child: Text(
                          create
                              ? l.workspaceCreateAction
                              : l.workspacePortSave,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkspaceField extends StatelessWidget {
  const _WorkspaceField({
    required this.controller,
    required this.label,
    required this.hint,
    required this.limit,
    this.onSubmit,
  });

  final TextEditingController controller;
  final String label, hint;
  final int limit;
  final VoidCallback? onSubmit;

  // Project files measure UTF-16 units. Never split an emoji or composed
  // character, and do not interfere with a pending IME composition.
  TextEditingValue _limit(TextEditingValue old, TextEditingValue value) {
    if (value.text.length <= limit || !value.composing.isCollapsed) {
      return value;
    }
    // Preserve the existing suffix if text is inserted in a full field.
    if (old.text.length == limit &&
        old.selection.isCollapsed &&
        old.composing.isCollapsed &&
        value.text.length > old.text.length &&
        old.selection.isValid &&
        value.text.startsWith(old.text.substring(0, old.selection.start)) &&
        value.text.endsWith(old.text.substring(old.selection.end))) {
      return old;
    }
    final result = StringBuffer();
    for (final glyph in value.text.characters) {
      if (result.length + glyph.length > limit) break;
      result.write(glyph);
    }
    return TextEditingValue(
      text: result.toString(),
      selection: TextSelection.collapsed(offset: result.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    final name = onSubmit != null;
    final secondary = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: context.palette.mutedText);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text.rich(
                TextSpan(
                  text: label,
                  children: [
                    if (!name)
                      TextSpan(
                        text: '  ·  ${context.l10n.workspaceOptional}',
                        style: secondary,
                      ),
                  ],
                ),
                style: DesktopMetrics.actionLabel,
              ),
            ),
            const SizedBox(width: DesktopMetrics.gap),
            ValueListenableBuilder(
              valueListenable: controller,
              builder: (context, value, _) =>
                  Text('${value.text.length} / $limit', style: secondary),
            ),
          ],
        ),
        const SizedBox(height: DesktopMetrics.gap),
        Semantics(
          label: label,
          child: TextField(
            key: ValueKey(name ? 'workspace name' : 'workspace description'),
            controller: controller,
            autofocus: name,
            minLines: name ? 1 : 3,
            maxLines: name ? 1 : 5,
            inputFormatters: [TextInputFormatter.withFunction(_limit)],
            textInputAction: name
                ? TextInputAction.done
                : TextInputAction.newline,
            onSubmitted: name ? (_) => onSubmit!() : null,
            decoration: InputDecoration(
              hintText: hint,
              filled: true,
              fillColor: context.palette.searchField,
              focusedBorder: OutlineInputBorder(
                borderRadius: DesktopMetrics.controlRadius,
                borderSide: BorderSide(color: context.palette.mutedText),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
