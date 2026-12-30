import 'dart:ui';

import '../logic/logic_blocks.dart';
import 'workspace_model.dart';
import 'workspace_project.dart';

/// Only the initial copy is built here. It uses the same links, interpreter
/// and persistence as any other editable project.
abstract final class VisualWork {
  static const id = 'example-visual-work';
  static const name = 'Visual work';

  static WorkspaceProject create(String description) {
    const blue = WorkspaceNodeColor.blue;
    const left = WorkspaceNodeColor.green;
    const right = WorkspaceNodeColor.orange;
    final replay =
        WorkspaceNode.logic(LogicBlockType.eegReplay, const Offset(4900, 5060))
          ..headerColor = blue
          ..outputLabels['features'] = 'μ · 8–12 Hz'
          ..outputColors['features'] = blue;
    final point = WorkspaceNode.logic(
      LogicBlockType.junction,
      const Offset(5286, 5115),
    )..headerColor = blue;
    final compare =
        WorkspaceNode.logic(LogicBlockType.condition, const Offset(5400, 5060))
          ..headerColor = blue
          ..settings['expression'] = 'value.left >= value.right'
          ..inputLabels['input'] = 'L / R'
          ..inputTypes['input'] = WorkspacePortType.object
          ..inputColors['input'] = blue
          ..outputLabels.addAll({'true': 'L ≥ R', 'false': 'R > L'})
          ..outputColors.addAll({'true': left, 'false': right});

    WorkspaceNode script(
      double y,
      String field,
      String label,
      WorkspaceNodeColor color,
    ) => WorkspaceNode.logic(LogicBlockType.script, Offset(5880, y))
      ..headerColor = color
      ..settings['script'] =
          'if has(value, "$field") {\n  emit output value.$field;\n} else {\n  drop;\n}'
      ..inputTypes['input'] = WorkspacePortType.object
      ..outputTypes['output'] = WorkspacePortType.number
      ..inputLabels['input'] = 'μ · $label'
      ..outputLabels['output'] = '$label (%)'
      ..inputColors['input'] = color
      ..outputColors['output'] = color;

    final upper = script(4830, 'left', 'L', left);
    final lower = script(5180, 'right', 'R', right);
    for (final node in [compare, upper, lower]) {
      node.settings['sampleInput'] = '{"left":57.7,"right":42.3}';
    }
    WorkspaceLink wire(WorkspaceNode from, String port, WorkspaceNode to) =>
        WorkspaceLink(
          source: from.id,
          output: port,
          target: to.id,
          input: 'input',
        );
    return WorkspaceProject(
      id: id,
      name: name,
      description: description,
      nodes: [replay, point, compare, upper, lower],
      links: [
        wire(replay, 'features', point),
        wire(point, 'output', compare),
        wire(compare, 'true', upper),
        wire(compare, 'false', lower),
      ],
    );
  }
}
