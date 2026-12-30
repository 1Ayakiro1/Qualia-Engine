import 'package:flutter/material.dart';

/// Logical pixels at 100%. Scale the window once, never individual controls.
abstract final class DesktopMetrics {
  static const double caption = 12;
  static const double secondary = 13;
  static const double body = 14;
  static const double subheading = 16;
  static const double heading = 18;
  static const double pageTitle = 24;

  static const double inline = 24;
  static const double compact = 32;
  static const double control = 36;
  static const double rail = 40;
  static const double smallIcon = 16;
  static const double icon = 18;
  static const double railIcon = 20;

  static const double tight = 4;
  static const double gap = 8;
  static const double workspaceHeader = control + 2 * gap;
  static const double inset = 12;
  static const double section = 16;
  static const double page = 24;
  static const controlPadding = EdgeInsets.symmetric(horizontal: inset);
  static const pagePadding = EdgeInsets.all(page);
  static const controlRadius = BorderRadius.all(Radius.circular(6));
  static const panelRadius = BorderRadius.all(Radius.circular(10));

  static const actionLabel = TextStyle(
    fontSize: body,
    height: 20 / body,
    fontWeight: FontWeight.w500,
    letterSpacing: 0,
  );
}
