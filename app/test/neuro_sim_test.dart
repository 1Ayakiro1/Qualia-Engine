import 'dart:io';

import 'package:bci_engine/core/modules/local_module_store.dart';
import 'package:bci_engine/core/modules/module_runtime.dart';
import 'package:bci_engine/core/workspace/workspace_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final package = Platform.environment['NEURO_SIM_QMOD'];
  test(
    'NeuroSim installs, receives routed inputs and follows instance lifecycle',
    () async {
      final temporary = await Directory('/tmp/opencode')
          .createTemp('neuro-sim-host-');
      final store = LocalModuleStore(root: temporary);
      final module = await store.installFile(File(package!));
      final source = await store.installFile(
        File('../modules/signal-input/dist/signal-input-0.1.0.qmod'),
      );
      final processes = <String, Process>{};
      final exited = <int>{};
      final statuses = <String, String>{};
      final values = <String, Map<String, dynamic>>{};
      var launches = 0;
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
          processes['${launches++}'] = process;
          process.exitCode.then((_) => exited.add(process.pid));
          return process;
        },
        onUpdate: (id, status, update) {
          statuses[id] = status;
          values[id] = {...?values[id], ...update};
        },
      );
      addTearDown(() async {
        runtime.dispose();
        await Future.wait(processes.values.map((process) => process.exitCode));
        await temporary.delete(recursive: true);
      });
      Future<void> waitFor(bool Function() ready) async {
        final deadline = DateTime.now().add(const Duration(seconds: 20));
        while (!ready()) {
          if (DateTime.now().isAfter(deadline)) fail('$statuses / $values');
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      }

      final a = WorkspaceNode(
        id: 'sim-a',
        module: module,
        inputs: ['drive', 'control'],
        outputs: [],
      );
      final b = WorkspaceNode(
        id: 'sim-b',
        module: module,
        inputs: ['drive', 'control'],
        outputs: [],
      );
      final sender = WorkspaceNode(
        id: 'source',
        module: source,
        inputs: [],
        outputs: ['signal'],
        settings: {'strength': .7},
      );
      final nodes = [a, b, sender];
      final library = [module, source];
      final links = [
        const WorkspaceLink(
          source: 'source',
          output: 'signal',
          target: 'sim-a',
          input: 'drive',
        ),
      ];
      runtime.sync('neuro-workspace', nodes, links, library);
      await waitFor(
        () =>
            values['sim-a']?['status'] != null &&
            values['sim-b']?['status'] != null &&
            statuses['source'] == 'running',
      );
      expect(processes.length, 3);
      expect(processes.values.map((process) => process.pid).toSet().length, 3);
      expect(values['sim-b']!['status'], contains('Ожидание'));
      runtime.event('source', 'send', true);
      await waitFor(
        () => '${values['sim-a']?['status']}'.contains('подключён'),
      );
      expect(values['sim-b']!['status'], contains('Ожидание'));

      runtime.routeOutput('source', 'signal', 'bad type', 32);
      expect(statuses['sim-a'], contains('input rejected'));
      runtime.routeOutput('source', 'signal', 2.0, 32);
      await waitFor(() => '${values['sim-a']?['status']}'.contains('Ошибка'));
      runtime.routeOutput('source', 'signal', .4, 32);
      await waitFor(
        () => '${values['sim-a']?['status']}'.contains('подключён'),
      );
      await waitFor(() => '${values['sim-a']?['status']}'.contains('прерван'));

      runtime.event('sim-a', 'show_window', true);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(processes.length, 3);

      final controlLinks = [
        const WorkspaceLink(
          source: 'source',
          output: 'signal',
          target: 'sim-a',
          input: 'control',
        ),
      ];
      runtime.sync('neuro-workspace', nodes, controlLinks, library);
      runtime.routeOutput('source', 'signal', {
        'version': 1,
        'sequence': 0,
        'drive': .6,
        'activation': [0, .2, .3, .9],
      }, 32);
      await waitFor(
        () => '${values['sim-a']?['status']}'.contains('подключён'),
      );
      runtime.routeOutput('source', 'signal', {
        'version': 1,
        'sequence': 0,
        'drive': .6,
      }, 32);
      await waitFor(() => '${values['sim-a']?['status']}'.contains('Ошибка'));
      runtime.routeOutput('source', 'signal', {
        'version': 1,
        'sequence': 1,
        'drive': .6,
        'target': 'sim-b',
      }, 32);
      expect(statuses['sim-a'], contains('input rejected'));
      expect(values['sim-b']!['status'], contains('Ожидание'));

      a.settings['enabled'] = false;
      runtime.sync('neuro-workspace', nodes, controlLinks, library);
      await waitFor(() => exited.length == 1);
      runtime.routeOutput('source', 'signal', {
        'version': 1,
        'sequence': 2,
        'drive': .8,
      }, 32);
      expect(values['sim-a']!['status'], contains('Ошибка'));
      expect(statuses['sim-b'], 'running');
      runtime.sync('other-workspace', [], [], library);
      await Future.wait(
        processes.values.map(
          (p) => p.exitCode.timeout(const Duration(seconds: 5)),
        ),
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
    skip: !Platform.isLinux || package == null,
  );
}
