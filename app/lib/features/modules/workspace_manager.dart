import '../../core/theme/desktop_metrics.dart';
import '../../core/theme/app_icons.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/workspace/workspace_archive.dart';
import '../../core/workspace/visual_work.dart';
import '../../core/workspace/workspace_project.dart';
import '../../core/theme/app_palette.dart';
import '../../core/workspace/workspace_repository.dart';
import '../../l10n/app_strings.dart';
import '../../state/workspace_state.dart';
import '../common/desktop_menu.dart';
import '../common/widgets.dart';
import 'workspace_editor_dialog.dart';

/// A deliberate checkpoint, independent from automatic crash recovery.
Future<bool> saveWorkspaceProgress(BuildContext context, WidgetRef ref) async {
  final controller = ref.read(workspaceProvider.notifier);
  // Saving a draft/checkpoint must never create or rename a workspace. New
  // workspaces are named explicitly through File -> New workspace; Ctrl+S and
  // the close guard only persist the current document.
  try {
    await controller.saveProgress();
    return true;
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.workspaceSaveFailed)));
    }
    return false;
  }
}

Future<bool> confirmWorkspaceClose(BuildContext context, WidgetRef ref) async {
  final controller = ref.read(workspaceProvider.notifier);
  if (!controller.hasUnsavedChanges) {
    try {
      await controller.flushRecovery();
      return true;
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.workspaceSaveFailed)),
        );
      }
      return false;
    }
  }
  final choice = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(context.l10n.workspaceUnsavedTitle),
      content: SizedBox(
        width: 420,
        child: Text(context.l10n.workspaceUnsavedMessage),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.l10n.textCancel198),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, 'discard'),
          child: Text(context.l10n.workspaceDiscard),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, 'save'),
          child: Text(context.l10n.workspaceSave),
        ),
      ],
    ),
  );
  if (!context.mounted || choice == null) return false;
  if (choice == 'save') return saveWorkspaceProgress(context, ref);
  try {
    await controller.discardProgress();
    return true;
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.workspaceSaveFailed)));
    }
    return false;
  }
}

Future<void> editWorkspace(
  BuildContext context,
  WidgetRef ref, {
  WorkspaceProject? project,
  bool naming = false,
}) async {
  final value = await showDialog<(String, String)>(
    context: context,
    builder: (dialog) => WorkspaceEditorDialog(
      project: project,
      naming: naming,
      onCancel: () => Navigator.pop(dialog),
      onSave: (name, description) => Navigator.pop(dialog, (name, description)),
    ),
  );
  if (value == null || !context.mounted) return;
  _applyWorkspaceDetails(ref, project, value.$1, value.$2);
}

void _applyWorkspaceDetails(
  WidgetRef ref,
  WorkspaceProject? project,
  String name,
  String description,
) {
  final controller = ref.read(workspaceProvider.notifier);
  if (project == null) {
    controller.createProject(name, description: description);
  } else {
    controller.editProject(project.id, name, description);
  }
}

Future<void> showWorkspaceManager(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => const _WorkspaceManager(),
);

/// Moving instances never installs a package or creates cross-project wires.
Future<void> moveWorkspaceNodes(
  BuildContext context,
  WidgetRef ref,
  Set<String> ids,
  String projectId,
) async {
  final graph = ref.read(workspaceProvider);
  final crossing = graph.links.any(
    (link) => ids.contains(link.source) != ids.contains(link.target),
  );
  if (crossing) {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.moduleMoveToWorkspace),
        content: SizedBox(
          width: 440,
          child: Text(context.l10n.moduleMoveConnectionsWarning),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.textCancel198),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.workspaceContinue),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !context.mounted ||
        ref.read(workspaceProvider).activeProjectId != graph.activeProjectId) {
      return;
    }
  }
  try {
    ref.read(workspaceProvider.notifier).moveNodesToProject(ids, projectId);
  } on FormatException catch (error) {
    if (context.mounted) {
      await _message(
        context,
        context.l10n.workspaceOperationFailed,
        error.message,
      );
    }
  }
}

Future<void> _message(BuildContext context, String title, String message) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(child: Text(message)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.textClose110),
          ),
        ],
      ),
    );

Future<void> installWorkspace(
  BuildContext context,
  WidgetRef ref,
  WorkspaceArchiveContents contents,
) async {
  final project = contents.project;
  final resolved = await resolveWorkspaceModules(
    project,
    ref.read(workspaceProvider).library,
  );
  if (!context.mounted) return;
  ref
      .read(workspaceProvider.notifier)
      .importProject(
        project,
        resolved,
        hiddenNodeIds: contents.hiddenNodeIds,
        hiddenModuleIds: contents.hiddenModuleIds,
        moduleActiveOverrides: contents.moduleActiveOverrides,
        removedModuleIds: contents.removedModuleIds,
        showLogicBlocks: contents.showLogicBlocks,
        showModuleBlocks: contents.showModuleBlocks,
      );
}

class _WorkspaceManager extends ConsumerStatefulWidget {
  const _WorkspaceManager();
  @override
  ConsumerState<_WorkspaceManager> createState() => _WorkspaceManagerState();
}

class _WorkspaceManagerState extends ConsumerState<_WorkspaceManager> {
  bool _busy = false;
  bool _editing = false;
  WorkspaceProject? _project;

  void _edit([WorkspaceProject? project]) => setState(() {
    _editing = true;
    _project = project;
  });

  void _backToList() => setState(() {
    _editing = false;
    _project = null;
  });

  Future<void> _operation(Future<void> Function() run) async {
    setState(() => _busy = true);
    try {
      await run();
    } on WorkspaceDependencyException catch (error) {
      if (mounted) {
        await _message(
          context,
          context.l10n.workspaceDependenciesUnavailable,
          error.missing.join('\n'),
        );
      }
    } catch (error) {
      if (mounted) {
        await _message(
          context,
          context.l10n.workspaceOperationFailed,
          '$error',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() => _operation(() async {
    final file = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(
          label: 'Qualia Workspace',
          extensions: ['qwork', 'qualia-workspace', 'zip', 'json'],
        ),
      ],
    );
    if (file == null) return;
    if (await file.length() > 2 * 1024 * 1024) {
      throw const FormatException('Workspace package exceeds 2 MiB.');
    }
    final bytes = await file.readAsBytes();
    WorkspaceArchiveContents contents;
    if (WorkspaceArchive.looksLikeArchive(bytes)) {
      contents = await WorkspaceArchive.decodeAsync(bytes);
    } else {
      // Keep old JSON packages importable for existing users.
      contents = WorkspaceArchiveContents(
        project: WorkspaceProject.fromPackage(
          jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>,
        ),
      );
    }
    if (!mounted) return;
    await installWorkspace(context, ref, contents);
  });
  Future<void> _importDirectory() => _operation(() async {
    final path = await getDirectoryPath(confirmButtonText: 'Open workspace');
    if (path == null) return;
    final contents = await WorkspaceArchive.decodeDirectoryContents(
      Directory(path),
    );
    if (!mounted) return;
    await installWorkspace(context, ref, contents);
  });
  Future<void> _export(WorkspaceProject project) => _operation(() async {
    final confirmed = await _confirm(
      context.l10n.workspaceExport,
      context.l10n.workspaceShareWarning,
    );
    if (!confirmed || !mounted) return;
    final location = await getSaveLocation(
      suggestedName:
          '${project.name.replaceAll(RegExp(r'[^a-zA-Z0-9_а-яА-Я-]'), '_')}.qwork',
    );
    if (location == null) return;
    final current = ref.read(workspaceProvider);
    final bytes = await WorkspaceArchive.encodeAsync(
      project,
      hiddenNodeIds: current.hiddenNodeIds,
      hiddenModuleIds: current.hiddenModuleIds,
      moduleActiveOverrides: current.moduleActiveOverrides,
      removedModuleIds: current.removedModuleIds,
      showLogicBlocks: current.showLogicBlocks,
      showModuleBlocks: current.showModuleBlocks,
    );
    await XFile.fromData(
      Uint8List.fromList(bytes),
      mimeType: 'application/zip',
    ).saveTo(location.path);
  });
  Future<void> _exportDirectory(WorkspaceProject project) =>
      _operation(() async {
        final parent = await getDirectoryPath(
          confirmButtonText: 'Save workspace',
        );
        if (parent == null) return;
        final safeName = project.name.replaceAll(
          RegExp(r'[^a-zA-Z0-9_а-яА-Я-]'),
          '_',
        );
        final destination = p.join(parent, '$safeName.qualia-workspace');
        final current = ref.read(workspaceProvider);
        if (project.id == current.activeProjectId) {
          await ref
              .read(workspaceProvider.notifier)
              .saveWorkspaceDirectory(destination);
        } else {
          await WorkspaceArchive.writeDirectory(
            Directory(destination),
            project,
            hiddenNodeIds: current.hiddenNodeIds,
            hiddenModuleIds: current.hiddenModuleIds,
            moduleActiveOverrides: current.moduleActiveOverrides,
            removedModuleIds: current.removedModuleIds,
            showLogicBlocks: current.showLogicBlocks,
            showModuleBlocks: current.showModuleBlocks,
          );
        }
      });
  Future<bool> _confirm(String title, String message) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: SizedBox(width: 440, child: Text(message)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.l10n.textCancel198),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.l10n.workspaceContinue),
            ),
          ],
        ),
      ) ??
      false;
  Future<void> _submit(WorkspaceProject project) => _operation(() async {
    final license = await showDialog<String>(
      context: context,
      builder: (_) => const _PublishWorkspaceDialog(),
    );
    if (license == null || !mounted) return;
    await WorkspaceRepository().submit(project, license: license);
    if (mounted) {
      await _message(
        context,
        context.l10n.workspaceSubmit,
        context.l10n.workspaceSubmitted,
      );
    }
  });
  @override
  Widget build(BuildContext context) {
    // A single modal route keeps the manager from dimming an already dimmed
    // canvas. Escape and the backdrop return to the list without saving.
    if (_editing) {
      return PopScope<void>(
        canPop: false,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _backToList();
        },
        child: WorkspaceEditorDialog(
          project: _project,
          onCancel: _backToList,
          onSave: (name, description) {
            _applyWorkspaceDetails(ref, _project, name, description);
            if (_project == null) {
              Navigator.pop(context);
            } else {
              _backToList();
            }
          },
        ),
      );
    }
    final state = ref.watch(workspaceProvider);
    return AlertDialog(
      insetPadding: const EdgeInsets.all(DesktopMetrics.section),
      title: Text(context.l10n.workspaceManager),
      content: SizedBox(
        width: 620,
        child: ListView(
          key: const PageStorageKey('workspace manager list'),
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          children: [
            Wrap(
              spacing: DesktopMetrics.gap,
              runSpacing: DesktopMetrics.gap,
              children: [
                FilledButton.icon(
                  icon: const Icon(AppIcons.add),
                  label: Text(context.l10n.workspaceCreate),
                  onPressed: _busy ? null : _edit,
                ),
                TextButton.icon(
                  icon: const Icon(AppIcons.fileOpen),
                  label: Text(context.l10n.workspaceImportFile),
                  onPressed: _busy ? null : _import,
                ),
                TextButton.icon(
                  icon: const Icon(AppIcons.folderOpen),
                  label: Text(context.l10n.workspaceImportFolder),
                  onPressed: _busy ? null : _importDirectory,
                ),
              ],
            ),
            const SizedBox(height: DesktopMetrics.section),
            if (_busy)
              const LinearProgressIndicator()
            else
              const Divider(height: 1),
            const SizedBox(height: DesktopMetrics.gap),
            ...state.projects.map((project) {
              final current = state.activeProjectId == project.id;
              return DesktopHoverTile(
                key: ValueKey(project.id),
                selected: current,
                keyboardFocusable: !current && !_busy,
                label: '${context.l10n.textOpen309}: ${project.name}',
                onTap: current || _busy
                    ? null
                    : () {
                        ref
                            .read(workspaceProvider.notifier)
                            .switchProject(project.id);
                        Navigator.pop(context);
                      },
                child: Padding(
                  padding: const EdgeInsets.all(DesktopMetrics.inset),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              project.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: DesktopMetrics.body,
                              ),
                            ),
                            const SizedBox(height: DesktopMetrics.tight),
                            if (project.description.isNotEmpty)
                              Text(
                                project.description,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            Text(
                              context.l10n.workspaceGraphSummary(
                                project.nodes.length,
                                project.links.length,
                              ),
                              style: TextStyle(
                                color: context.palette.mutedText,
                                fontSize: DesktopMetrics.secondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: DesktopMetrics.gap),
                      if (current) ...[
                        const Icon(
                          AppIcons.check,
                          size: DesktopMetrics.smallIcon,
                        ),
                        const SizedBox(width: DesktopMetrics.tight),
                        Text(
                          context.l10n.workspaceCurrent,
                          style: const TextStyle(
                            fontSize: DesktopMetrics.secondary,
                          ),
                        ),
                      ] else
                        Tooltip(
                          message: context.l10n.textOpen309,
                          child: Icon(
                            AppIcons.folderOpen,
                            color: context.palette.mutedText,
                            size: DesktopMetrics.icon,
                          ),
                        ),
                      const SizedBox(width: DesktopMetrics.gap),
                      DesktopMenuButton<String>(
                        tooltip: context.l10n.workspaceProjectActions,
                        entries: [
                          DesktopMenuEntry(
                            value: 'edit',
                            label: context.l10n.workspaceEdit,
                            enabled: !_busy,
                          ),
                          DesktopMenuEntry(
                            value: 'export',
                            label: context.l10n.workspaceExport,
                            enabled: !_busy,
                          ),
                          DesktopMenuEntry(
                            value: 'export_directory',
                            label: context.l10n.workspaceExportFolder,
                            enabled: !_busy,
                          ),
                          DesktopMenuEntry(
                            value: 'publish',
                            label: context.l10n.workspaceSubmit,
                            enabled: !_busy,
                          ),
                          DesktopMenuEntry(
                            value: 'delete',
                            label: context.l10n.workspaceDelete,
                            dividerBefore: true,
                            enabled: !_busy,
                          ),
                        ],
                        onSelected: (action) async {
                          if (action == 'edit') {
                            _edit(project);
                          } else if (action == 'export') {
                            await _export(project);
                          } else if (action == 'export_directory') {
                            await _exportDirectory(project);
                          } else if (action == 'publish') {
                            await _submit(project);
                          } else if (action == 'delete' &&
                              await _confirm(
                                context.l10n.workspaceDelete,
                                context.l10n.workspaceDeleteConfirm(
                                  project.name,
                                ),
                              )) {
                            if (!mounted) return;
                            ref
                                .read(workspaceProvider.notifier)
                                .deleteProject(project.id);
                          }
                        },
                        child: const Padding(
                          padding: EdgeInsets.all(DesktopMetrics.gap),
                          child: Icon(AppIcons.more, size: 18),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
            if (state.offersVisualWork) ...[
              const Divider(height: DesktopMetrics.section),
              DesktopHoverTile(
                label: VisualWork.name,
                onTap: _busy
                    ? null
                    : () {
                        ref
                            .read(workspaceProvider.notifier)
                            .openVisualWork(context.l10n.visualWorkDescription);
                        Navigator.pop(context);
                      },
                child: Padding(
                  padding: const EdgeInsets.all(DesktopMetrics.inset),
                  child: Row(
                    children: [
                      const Icon(
                        AppIcons.waveform,
                        size: DesktopMetrics.railIcon,
                      ),
                      const SizedBox(width: DesktopMetrics.inset),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              VisualWork.name,
                              style: DesktopMetrics.actionLabel,
                            ),
                            const SizedBox(height: DesktopMetrics.tight),
                            Text(
                              context.l10n.visualWorkDescription,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: context.palette.mutedText),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: DesktopMetrics.inset),
                      const Icon(
                        AppIcons.caretRight,
                        size: DesktopMetrics.smallIcon,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(context.l10n.textClose110),
        ),
      ],
    );
  }
}

class _PublishWorkspaceDialog extends StatefulWidget {
  const _PublishWorkspaceDialog();
  @override
  State<_PublishWorkspaceDialog> createState() =>
      _PublishWorkspaceDialogState();
}

class _PublishWorkspaceDialogState extends State<_PublishWorkspaceDialog> {
  String _license = 'CC-BY-4.0';
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.workspaceSubmit),
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(context.l10n.workspaceShareWarning),
          const SizedBox(height: DesktopMetrics.inset),
          Text(context.l10n.workspaceReviewNotice),
          const SizedBox(height: DesktopMetrics.section),
          DesktopSelectField<String>(
            label: context.l10n.textLicense103,
            valueLabel: _license,
            entries: [
              for (final license in ['CC0-1.0', 'CC-BY-4.0', 'CC-BY-SA-4.0'])
                DesktopMenuEntry(value: license, label: license),
            ],
            onSelected: (value) => setState(() => _license = value),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.textCancel198),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _license),
        child: Text(context.l10n.workspaceSubmit),
      ),
    ],
  );
}
