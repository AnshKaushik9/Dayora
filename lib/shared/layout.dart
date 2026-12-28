import 'package:material_ui/material_ui.dart';

import '../core/palette.dart';
import '../core/tokens.dart';
import 'controls.dart';
import 'page_scroll.dart';
import 'surface.dart';

enum Window {
  compact,
  medium,
  expanded;

  static Window at(double width) => width < 600
      ? compact
      : width < 840
      ? medium
      : expanded;
  static Window of(BuildContext c) => at(MediaQuery.sizeOf(c).width);
  double get padding => this == compact ? Space.page : Space.section;
}

/// Large text on a narrow screen: secondary values move to their own line.
bool crowded(BuildContext c) =>
    MediaQuery.sizeOf(c).width < 480 &&
    MediaQuery.textScalerOf(c).scale(10) >= 15;

class DayPage extends StatelessWidget {
  const DayPage(
    this.title,
    this.children, {
    this.onBack,
    this.subtitle,
    this.headerActions = const [],
    this.floatingActionButton,
    this.form = false,
    this.overline,
    this.raisedBack = false,
    this.bottomBar,
    this.onRefresh,
    super.key,
  });
  final String title;
  final String? subtitle, overline;
  final Widget? bottomBar;

  /// Main pages can be pulled down to refresh.
  final RefreshCallback? onRefresh;

  /// White circular Back used by the Notes collections.
  final bool raisedBack;
  final List<Widget> children;
  final bool form;
  final VoidCallback? onBack;
  final List<Widget> headerActions;
  final Widget? floatingActionButton;
  @override
  Widget build(BuildContext context) {
    final window = Window.of(context);
    final text = Theme.of(context).textTheme;
    // Icon buttons keep their size; labels and badges grow with the text.
    final stack =
        crowded(context) &&
        headerActions.any((w) => w is! HeaderButton && w is! SymbolButton);
    return Scaffold(
      floatingActionButton: floatingActionButton,
      bottomNavigationBar: bottomBar,
      body: SafeArea(
        bottom: false,
        child: PageScroll(
          onRefresh: onRefresh,
          padding: EdgeInsets.fromLTRB(
            window.padding,
            12,
            window.padding,
            24 + MediaQuery.paddingOf(context).bottom,
          ),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: form ? 560 : 1120),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.md,
                children: [
                  Row(
                    spacing: onBack != null && !raisedBack ? 0 : Space.md,
                    children: [
                      if (onBack != null && raisedBack)
                        HeaderButton(Icons.arrow_back, 'Back', onBack)
                      else if (onBack != null)
                        Transform.translate(
                          offset: const Offset(-12, 0),
                          child: SymbolButton(
                            Icons.arrow_back,
                            'Back',
                            onBack,
                            size: 22,
                          ),
                        ),
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (overline != null)
                                Text(
                                  overline!,
                                  style: text.labelSmall!.copyWith(
                                    color: context.palette.body,
                                  ),
                                ),
                              Text(
                                title,
                                style: window == Window.compact
                                    ? onBack == null
                                          ? text.pageTitle
                                          : text.subpageTitle
                                    : text.headlineLarge,
                              ),
                              if (subtitle != null)
                                Text(
                                  subtitle!,
                                  style: text.bodyMedium!.copyWith(
                                    color: context.palette.muted,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      if (!stack) ...headerActions,
                    ],
                  ),
                  if (stack)
                    Wrap(spacing: 8, runSpacing: 8, children: headerActions),
                  ...children,
                  if (floatingActionButton != null) const SizedBox(height: 64),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AdaptiveGrid extends StatelessWidget {
  const AdaptiveGrid(this.children, {super.key, this.noteGrid});
  final bool? noteGrid;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (c, b) {
      final count = switch (noteGrid) {
        false => 1,
        true when MediaQuery.textScalerOf(c).scale(16) <= 19 =>
          (b.maxWidth / 160).floor().clamp(1, 4),
        _ => (b.maxWidth / 264).floor().clamp(1, Window.of(c).index + 1),
      };
      final width = (b.maxWidth - Space.md * (count - 1)) / count;
      return Wrap(
        spacing: Space.md,
        runSpacing: Space.md,
        children: [for (final w in children) SizedBox(width: width, child: w)],
      );
    },
  );
}
