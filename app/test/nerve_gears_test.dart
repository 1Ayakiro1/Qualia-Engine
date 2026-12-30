import 'dart:io';

import 'package:bci_engine/core/modules/local_module_store.dart';
import 'package:bci_engine/core/modules/module_runtime.dart';
import 'package:bci_engine/core/workspace/workspace_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final package = Platform.environment['NERVE_GEARS_QMOD'];
  test(
    'bundled NerveGears installs, isolates instances and follows host lifecycle',
    () async {
      final temporary = await Directory('/tmp/opencode')
          .createTemp('nerve-gears-host-');
      final processes = <Process>[];
      final statuses = <String, String>{};
      final values = <String, Map<String, dynamic>>{};
      final store = LocalModuleStore(root: temporary);
      final module = await store.installFile(File(package!));
      final runtime = ModuleRuntime(
        store: store,
        launchPackaged: (command) async {
          final process = await Process.start(
            command.executable,
            command.arguments,
            workingDirectory: command.directory,
            environment: {
              'QT_QPA_PLATFORM': 'offscreen',
              'PYTHONHOME': '/nonexistent',
              'PYTHONPATH': '/nonexistent',
              'PATH': '/nonexistent',
            },
          );
          processes.add(process);
          return process;
        },
        onUpdate: (id, status, update) {
          statuses[id] = status;
          values[id] = {...?values[id], ...update};
        },
      );
      addTearDown(() async {
        runtime.dispose();
        await Future.wait(processes.map((process) => process.exitCode));
        await temporary.delete(recursive: true);
      });
      Future<void> waitFor(bool Function() ready) async {
        final deadline = DateTime.now().add(const Duration(seconds: 20));
        while (!ready()) {
          if (DateTime.now().isAfter(deadline)) {
            fail('No expected state: $statuses / $values');
          }
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      }

      final a = WorkspaceNode(id: 'demo-a', module: module);
      final b = WorkspaceNode(id: 'demo-b', module: module);
      runtime.sync('presentation', [a, b], [], [module]);
      await waitFor(
        () =>
            values['demo-a']?['status'] != null &&
            values['demo-b']?['status'] != null,
      );
      expect(processes.length, 2);
      expect(processes[0].pid, isNot(processes[1].pid));
      expect(statuses.values, everyElement('running'));
      expect(values['demo-a']!['status'], contains('симуляция'));
      runtime.event('demo-a', 'show_window', true);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(statuses['demo-b'], 'running');
      processes[0].kill(ProcessSignal.sigkill);
      await processes[0].exitCode.timeout(const Duration(seconds: 5));
      // Concurrent launches need not complete in node order.
      await waitFor(() => statuses.values.any((status) => status != 'running'));
      expect(statuses.values.where((status) => status == 'running'), hasLength(1));
      expect(processes.length, 2);
      runtime.sync('another-workspace', [], [], [module]);
      await processes[1].exitCode.timeout(const Duration(seconds: 5));
    },
    skip: !Platform.isLinux || package == null,
  );
}
