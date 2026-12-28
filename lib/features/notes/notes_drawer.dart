import 'dart:math';

import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../core/tokens.dart';
import '../../shared/motion.dart';
import '../../shared/surface.dart';
import 'account_store.dart';

/// Where a drawer choice leads. [label] is set for [label] places only.
enum NotesPlace { notes, label, editLabels, newLabel, archive, deleted }

typedef NotesChoice = ({NotesPlace place, String? label});

/// Slides the Notes menu over the whole app, including the navigation bar.
Future<NotesChoice?> openNotesDrawer(
  BuildContext context, {
  required List<Document> labels,
  required NotesChoice current,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  return Navigator.of(context, rootNavigator: true).push(
    _DrawerRoute(
      labels: labels,
      current: current,
      scrim: context.palette.scrim,
      still: MediaQuery.disableAnimationsOf(context),
    ),
  );
}

class _DrawerRoute extends PopupRoute<NotesChoice> {
  _DrawerRoute({
    required this.labels,
    required this.current,
    required this.scrim,
    required this.still,
  });
  final List<Document> labels;
  final NotesChoice current;
  final Color scrim;
  final bool still;

  @override
  Color get barrierColor => scrim;
  @override
  bool get barrierDismissible => true;
  @override
  String get barrierLabel => 'Close menu';
  @override
  Curve get barrierCurve => Curves.linear;
  @override
  Duration get transitionDuration => still ? Duration.zero : Motion.sheet;
  @override
  Duration get reverseTransitionDuration =>
      still ? Duration.zero : Motion.dismiss;

  static final _spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 420,
  );

  Simulation _settle(double end, [double velocity = 0]) => SpringSimulation(
    _spring,
    controller!.value,
    end,
    velocity,
    tolerance: const Tolerance(distance: .002, velocity: .02),
  );

  @override
  Simulation? createSimulation({required bool forward}) =>
      still ? null : _settle(forward ? 1 : 0);

  void _drag(double part) {
    if (isCurrent) controller!.value = (controller!.value + part).clamp(.01, 1);
  }

  void _release(double velocity) {
    if (!isCurrent) return;
    if (velocity < -1 || velocity < 1 && controller!.value < .5) {
      navigator!.pop();
    } else {
      controller!.animateWith(_settle(1, max(velocity, 0)));
    }
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondary,
  ) {
    final width = min(320.0, MediaQuery.sizeOf(context).width - 56);
    return Align(
      alignment: Alignment.centerLeft,
      child: SlideTransition(
        position: animation.drive(
          Tween(begin: const Offset(-1, 0), end: Offset.zero),
        ),
        child: GestureDetector(
          onHorizontalDragUpdate: (move) => _drag(move.delta.dx / width),
          onHorizontalDragEnd: (end) =>
              _release(end.velocity.pixelsPerSecond.dx / width),
          onHorizontalDragCancel: () => _release(0),
          child: SizedBox(
            width: width,
            height: double.infinity,
            child: Arriving(
              child: _Menu(labels, current, (choice) {
                if (isCurrent) navigator!.pop(choice);
              }),
            ),
          ),
        ),
      ),
    );
  }
}

class _Menu extends StatelessWidget {
  const _Menu(this.labels, this.current, this.choose);
  final List<Document> labels;
  final NotesChoice current;
  final ValueChanged<NotesChoice> choose;

  @override
  Widget build(BuildContext context) {
    final p = context.palette, t = Theme.of(context).textTheme;
    Widget item(
      IconData icon,
      String title,
      NotesPlace place, [
      String? label,
    ]) {
      final choice = (place: place, label: label);
      final active = choice == current;
      return Semantics(
        selected: active,
        button: true,
        child: Material(
          color: active ? p.selected : Colors.transparent,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => choose(choice),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  spacing: 16,
                  children: [
                    Icon(icon, size: 22, color: active ? p.focus : p.body),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: t.rowTitle.copyWith(
                          color: active ? p.focus : p.ink,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final line = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Divider(height: 1, thickness: 1, color: p.divider),
    );
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: 'Notes menu',
      child: Material(
        color: p.sheet,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.horizontal(right: Radius.circular(16)),
        ),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          right: false,
          child: ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Semantics(
                  header: true,
                  child: Text('Dayora', style: t.pageTitle),
                ),
              ),
              item(Icons.lightbulb_outline, 'Notes', NotesPlace.notes),
              line,
              Padding(
                padding: const EdgeInsets.only(left: 16),
                child: Row(
                  children: [
                    Expanded(child: Caption('Labels')),
                    TextButton(
                      onPressed: () =>
                          choose((place: NotesPlace.editLabels, label: null)),
                      child: const Text('Edit'),
                    ),
                  ],
                ),
              ),
              for (final label in labels)
                item(
                  Icons.label_outline,
                  label['name'] as String? ?? '',
                  NotesPlace.label,
                  label['label_id'] as String?,
                ),
              item(Icons.add, 'Create new label', NotesPlace.newLabel),
              line,
              item(Icons.archive_outlined, 'Archive', NotesPlace.archive),
              item(Icons.delete_outline, 'Deleted', NotesPlace.deleted),
            ],
          ),
        ),
      ),
    );
  }
}
