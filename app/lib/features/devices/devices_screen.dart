import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/logic_blocks.dart';
import '../../core/native/engine_bindings.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/app_palette.dart';
import '../../core/workspace/workspace_model.dart';
import '../../l10n/app_strings.dart';
import '../../state/app_state.dart';
import '../../state/headset.dart';
import '../../state/workspace_state.dart';
import '../common/widgets.dart';
import 'headset_settings.dart';

String sourceName(BuildContext context, LslStreamDescriptor source) =>
    identical(source, HeadsetSession.demo)
    ? context.l10n.textEEGSimulator258
    : source.name.isEmpty
    ? source.sourceId
    : source.name;

class DevicesScreen extends ConsumerWidget {
  const DevicesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(headsetProvider);
    final l = context.l10n;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: ListenableBuilder(
        listenable: session,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l.headset, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            _Sources(session),
            if (session.active != null) ...[
              const SizedBox(height: 16),
              HeadsetStatus(session),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    icon: const Icon(AppIcons.sliders),
                    onPressed: () => showHeadsetDialog(context),
                    label: Text(l.headsetSetup),
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(AppIcons.heartbeat),
                    onPressed: () => ref
                        .read(navSectionProvider.notifier)
                        .select(SectionId.calibration),
                    label: Text(l.calibration),
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(AppIcons.add),
                    onPressed: () {
                      final graph = ref.read(workspaceProvider.notifier);
                      final state = ref.read(workspaceProvider);
                      final pos = _freePosition(state.nodes);
                      if (!state.showLogicBlocks) {
                        graph.setBlockVisibility(logic: true);
                      }
                      final node = graph.addLogicBlock(
                        LogicBlockType.headset,
                        pos,
                      );
                      graph.bindHeadset(node, session.connection);
                      ref
                          .read(navSectionProvider.notifier)
                          .select(SectionId.modules);
                    },
                    label: Text(l.headsetAdd),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                l.headsetPorts,
                style: TextStyle(color: context.palette.mutedText),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Offset _freePosition(List<WorkspaceNode> nodes) {
    var pos = const Offset(4820, 4820);
    for (var i = 0; i < nodes.length; i++) {
      if (!nodes.any(
        (n) => (n.position & Size(n.width, n.height)).overlaps(
          pos & const Size(300, 240),
        ),
      )) {
        break;
      }
      pos += const Offset(0, 260);
    }
    return pos;
  }
}

class _Sources extends StatelessWidget {
  const _Sources(this.session);
  final HeadsetSession session;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final active = session.active;
    final sources = [
      HeadsetSession.demo,
      if (active != null && !session.demoActive) active,
      ...session.streams.where(
        (s) => session.demoActive || s.sourceId != active?.sourceId,
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: 8,
          spacing: 16,
          children: [
            Text(
              l.headsetChoose,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            OutlinedButton.icon(
              onPressed: session.busy ? null : session.discover,
              icon: const Icon(AppIcons.signal),
              label: Text(l.lslDiscover),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          session.busy
              ? l.lslSearching
              : session.searched
              ? l.lslFound(session.streams.length)
              : l.lslDiscoveryHint,
          style: TextStyle(color: context.palette.mutedText),
        ),
        for (final source in sources)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: OutlinedButton(
              key: ObjectKey(source),
              onPressed: session.busy || !HeadsetSession.supported(source)
                  ? null
                  : () => session.connect(
                      identical(source, active) ? null : source,
                    ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  children: [
                    Icon(
                      identical(source, active)
                          ? AppIcons.checkCircle
                          : AppIcons.circle,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        l.signalSourceDescription(
                              sourceName(context, source),
                              source.channels,
                              source.nominalRate.toString(),
                            ) +
                            (identical(source, HeadsetSession.demo)
                                ? ''
                                : '\n${source.type} · ${source.sourceId}'),
                      ),
                    ),
                    if (identical(source, active))
                      DesktopTooltip(
                        message: l.headsetDisconnect,
                        child: Icon(
                          AppIcons.plugOff,
                          semanticLabel: l.headsetDisconnect,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        if (session.issue != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Semantics(
              liveRegion: true,
              child: Text(switch (session.issue!) {
                HeadsetIssue.unavailable => l.lslUnavailable,
                HeadsetIssue.open => l.lslOpenFailed,
                HeadsetIssue.lost => l.headsetLost,
                HeadsetIssue.storage => l.headsetStorage,
              }),
            ),
          ),
      ],
    );
  }
}

class HeadsetStatus extends StatelessWidget {
  const HeadsetStatus(this.session, {super.key});
  final HeadsetSession session;
  @override
  Widget build(BuildContext context) {
    final source = session.active;
    final profile = session.profile;
    final l = context.l10n;
    if (source == null || profile == null) return Text(l.headsetChoose);
    final clock = session.correction;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${sourceName(context, source)} · ${l.headsetChannels}: ${profile.selected.length}/${source.channels} · ×${profile.gain.toStringAsFixed(1)}',
        ),
        ValueListenableBuilder<double?>(
          valueListenable: session.level,
          builder: (context, level, _) => Text(
            !session.locked
                ? l.headsetUnlocked
                : session.issue == HeadsetIssue.lost
                ? l.headsetLost
                : level == null
                ? l.headsetWaiting
                : 'RMS ${level.toStringAsPrecision(4)}',
          ),
        ),
        if (clock != null)
          Text(
            '${l.headsetClock}: ${(clock.$1 * 1000).toStringAsFixed(2)} / ${(clock.$2 * 1000).toStringAsFixed(2)} ms',
          ),
        if (profile.motor != null)
          Text(
            '${l.trialActive} · ${profile.motor!.left ? l.trialLeft : l.trialRight}',
          ),
      ],
    );
  }
}

Future<void> showHeadsetDialog(BuildContext context, {WorkspaceNode? node}) =>
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: FocusTraversalGroup(
            policy: WidgetOrderTraversalPolicy(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 12, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          context.l10n.headsetSetup,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      DesktopIconButton(
                        icon: AppIcons.close,
                        tooltip: context.l10n.textClose110,
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: Consumer(
                      builder: (context, ref, _) {
                        final session = ref.watch(headsetProvider);
                        return ListenableBuilder(
                          listenable: session,
                          builder: (context, _) => Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _Sources(session),
                              if (session.profile != null) ...[
                                const SizedBox(height: 16),
                                HeadsetStatus(session),
                                const SizedBox(height: 16),
                                HeadsetSettings(
                                  key: ObjectKey(session.connection),
                                  session: session,
                                  onApply: (profile) {
                                    session.configure(profile);
                                    if (node != null) {
                                      ref
                                          .read(workspaceProvider.notifier)
                                          .bindHeadset(
                                            node,
                                            session.connection,
                                          );
                                    }
                                    Navigator.pop(context);
                                  },
                                  bind:
                                      node != null &&
                                      node.headsetBinding?.connection !=
                                          session.connection,
                                ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

class HeadsetNodeControl extends ConsumerWidget {
  const HeadsetNodeControl(this.node, {super.key, this.compact = false});
  final WorkspaceNode node;
  final bool compact;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(headsetProvider);
    final l = context.l10n;
    final project = ref.watch(
      workspaceProvider.select((s) => s.activeProjectId),
    );
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final bound =
            session.active != null &&
            node.headsetBinding?.project == project &&
            node.headsetBinding?.connection == session.connection;
        final action = TextButton.icon(
          icon: const Icon(AppIcons.sliders),
          onPressed: () => showHeadsetDialog(context, node: node),
          label: Text(
            bound
                ? '${sourceName(context, session.active!)} · ${session.profile!.selected.length} ch'
                : l.headsetChoose,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        );
        if (compact) {
          return Row(
            children: [
              Expanded(child: action),
              if (bound)
                DesktopIconButton(
                  icon: AppIcons.linkOff,
                  tooltip: l.headsetUnbind,
                  onPressed: () => ref
                      .read(workspaceProvider.notifier)
                      .bindHeadset(node, null),
                ),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            action,
            if (bound) ...[
              HeadsetStatus(session),
              TextButton(
                onPressed: () => ref
                    .read(workspaceProvider.notifier)
                    .bindHeadset(node, null),
                child: Text(l.headsetUnbind),
              ),
            ],
            Text(l.headsetPorts),
          ],
        );
      },
    );
  }
}
