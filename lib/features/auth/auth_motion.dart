import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../core/tokens.dart';
import '../../shared/brand.dart';
import '../../shared/controls.dart';
import '../../shared/layout.dart';
import '../../shared/motion.dart';

/// The logo and its line on the first page of a start.
class AuthEntrance extends StatelessWidget {
  const AuthEntrance({required this.child, this.logo = false, super.key});
  final Widget child;
  final bool logo;
  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Motion.logo,
      curve: enterCurve,
      child: child,
      builder: (c, v, w) => Opacity(
        opacity: v,
        child: Transform.translate(
          offset: Offset(0, (1 - v) * (logo ? 10 : 14)),
          child: Transform.scale(scale: logo ? .92 + .08 * v : 1, child: w),
        ),
      ),
    );
  }
}

/// Moves [child] into place together with the fade of its page, so one page
/// change is one movement.
class AuthArrival extends StatelessWidget {
  const AuthArrival({required this.from, required this.child, super.key});
  final Offset from;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final page = ModalRoute.of(context)?.animation;
    if (page == null || MediaQuery.disableAnimationsOf(context)) return child;
    return AnimatedBuilder(
      animation: page,
      child: child,
      builder: (_, child) => Transform.translate(
        offset: from * (1 - enterCurve.transform(page.value)),
        child: child,
      ),
    );
  }
}

/// Room for something that comes and goes, such as an error. What follows
/// moves there instead of jumping.
class Room extends StatelessWidget {
  const Room(this.child, {super.key});
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final content = child ?? const SizedBox(width: double.infinity);
    return MediaQuery.disableAnimationsOf(context)
        ? content
        : AnimatedSize(
            duration: Motion.selection,
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: content,
          );
  }
}

class AuthSurface extends StatelessWidget {
  const AuthSurface({
    required this.heading,
    required this.subtitle,
    required this.form,
    required this.showBack,
    required this.back,
    required this.welcome,
    this.returning = false,
    super.key,
  });

  /// Login lies before the other forms, so it arrives from the other side.
  final bool returning;
  final String heading, subtitle;
  final Widget form;
  final bool welcome, showBack;
  final VoidCallback? back;
  @override
  Widget build(BuildContext context) {
    final p = context.palette, t = Theme.of(context).textTheme;
    // The keyboard covers the navigation area of Android. The page keeps its
    // full height below it, so only the visible part changes.
    final safe = MediaQuery.viewPaddingOf(context);
    final header = 194.0 + MediaQuery.paddingOf(context).top;
    final from = welcome
        ? const Offset(0, 18)
        : Offset(returning ? -16 : 16, 0);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
      ),
      child: Scaffold(
        backgroundColor: p.surface,
        resizeToAvoidBottomInset: false,
        body: LayoutBuilder(
          builder: (c, b) => Padding(
            // Android already moves the keyboard frame by frame.
            padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
            child: SingleChildScrollView(
              key: const ValueKey('auth-scroll'),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: b.maxHeight),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: ColoredBox(color: const Color(0xff7189ef)),
                    ),
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      height: header + 52,
                      child: const CustomPaint(painter: _Waves()),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SafeArea(
                          bottom: false,
                          child: Center(
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: 480,
                                minHeight: 194,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  11,
                                  20,
                                  25,
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    SizedBox(
                                      height: 54,
                                      child: Stack(
                                        alignment: Alignment.center,
                                        children: [
                                          HeroMode(
                                            enabled:
                                                !MediaQuery.disableAnimationsOf(
                                                  context,
                                                ),
                                            child: const Hero(
                                              tag: 'auth-brand',
                                              child: DayoraWordmark(
                                                width: 104,
                                                inverse: true,
                                              ),
                                            ),
                                          ),
                                          if (showBack)
                                            Align(
                                              alignment: Alignment.centerLeft,
                                              child: _BackButton(
                                                onTap: back,
                                                child: SizedBox(
                                                  height: 48,
                                                  child: Row(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    spacing: 6,
                                                    children: [
                                                      Icon(
                                                        Icons.arrow_back,
                                                        color: Colors.white,
                                                        size: 20,
                                                        semanticLabel:
                                                            crowded(c)
                                                            ? 'Back'
                                                            : null,
                                                      ),
                                                      // Large text would meet the logo.
                                                      if (!crowded(c))
                                                        Text(
                                                          'Back',
                                                          style: t.labelLarge!
                                                              .copyWith(
                                                                color: Colors
                                                                    .white,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w500,
                                                              ),
                                                        ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    AuthArrival(
                                      from: welcome ? Offset.zero : from,
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        spacing: 5,
                                        children: [
                                          Semantics(
                                            header: true,
                                            child: Text(
                                              heading,
                                              style: t.headlineMedium!
                                                  .sized(
                                                    welcome ? 30 : 24,
                                                    36,
                                                    FontWeight.w600,
                                                  )
                                                  .copyWith(
                                                    color: Colors.white,
                                                  ),
                                            ),
                                          ),
                                          Text(
                                            subtitle,
                                            style: t.labelLarge!.copyWith(
                                              fontWeight: FontWeight.w500,
                                              color: Colors.white,
                                              letterSpacing: 0,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        AuthArrival(
                          from: welcome ? from : Offset.zero,
                          child: SizedBox(
                            child: Container(
                              decoration: BoxDecoration(
                                color: p.surface,
                                borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(32),
                                ),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x2e0a0f28),
                                    blurRadius: 30,
                                    offset: Offset(0, -8),
                                  ),
                                ],
                              ),
                              child: SafeArea(
                                top: false,
                                maintainBottomViewPadding: true,
                                child: Align(
                                  alignment: Alignment.topCenter,
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(
                                      minHeight:
                                          (b.maxHeight - header - safe.bottom)
                                              .clamp(0.0, double.infinity),
                                      maxWidth: 480,
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        24,
                                        28,
                                        24,
                                        20,
                                      ),
                                      child: AuthArrival(
                                        from: welcome ? Offset.zero : from,
                                        child: form,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BackButton extends StatelessWidget {
  const _BackButton({required this.onTap, required this.child});
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => PressSense(
    enabled: onTap != null,
    builder: (_, down) => DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: Space.control,
        color: Colors.white.withValues(alpha: down ? .18 : 0),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: Space.control,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: child,
        ),
      ),
    ),
  );
}

class _Waves extends CustomPainter {
  const _Waves();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 390, size.height / 280);
    const rect = Rect.fromLTWH(0, 0, 390, 280);
    Paint gradient(int a, int b) => Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(a), Color(b)],
      ).createShader(rect);
    canvas.drawRect(rect, gradient(0xff151b42, 0xff27398a));
    canvas.drawPath(
      Path()
        ..moveTo(0, 105)
        ..cubicTo(90, 55, 180, 150, 280, 90)
        ..cubicTo(335, 58, 368, 68, 390, 82)
        ..lineTo(390, 280)
        ..lineTo(0, 280)
        ..close(),
      gradient(0xd94263eb, 0xd96b84ff),
    );
    canvas.drawPath(
      Path()
        ..moveTo(0, 165)
        ..cubicTo(105, 120, 200, 200, 310, 135)
        ..cubicTo(350, 112, 375, 120, 390, 130)
        ..lineTo(390, 280)
        ..lineTo(0, 280)
        ..close(),
      gradient(0x867c93ff, 0x62b1c1ff),
    );
    canvas.drawPath(
      Path()
        ..moveTo(-20, 40)
        ..cubicTo(80, 10, 165, 90, 270, 35)
        ..cubicTo(330, 8, 365, 18, 410, 32)
        ..lineTo(410, 0)
        ..lineTo(-20, 0)
        ..close(),
      Paint()..color = const Color(0x594263eb),
    );
  }

  @override
  bool shouldRepaint(_Waves old) => false;
}

class WelcomeIllustration extends StatelessWidget {
  const WelcomeIllustration({super.key});
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: MediaQuery.withNoTextScaling(
      child: SizedBox(
        height: (MediaQuery.sizeOf(context).height - 360).clamp(130.0, 310.0),
        child: Builder(
          builder: (c) {
            Widget card(
              double y,
              double angle,
              int color,
              IconData icon,
              String label,
              String detail, {
              bool alarm = false,
            }) => Positioned(
              left: alarm ? 8 : 22,
              right: alarm ? 8 : 22,
              top: y,
              child: Transform.rotate(
                angle: angle,
                child: Container(
                  height: alarm ? 172 : 96,
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Color(color),
                    borderRadius: BorderRadius.circular(24),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x30151b42),
                        blurRadius: 22,
                        offset: Offset(0, 6),
                      ),
                    ],
                  ),
                  child: DefaultTextStyle(
                    style: TextStyle(
                      fontFamily: 'DM Sans',
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: color == 0xffccd8ff
                          ? const Color(0xff151b42)
                          : Colors.white,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              icon,
                              size: 17,
                              color: color == 0xffccd8ff
                                  ? const Color(0xff151b42)
                                  : Colors.white,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Text(detail, style: const TextStyle(fontSize: 12)),
                          ],
                        ),
                        if (alarm) ...[
                          const Spacer(),
                          const Text.rich(
                            TextSpan(
                              text: '7:30',
                              style: TextStyle(
                                fontSize: 52,
                                height: 1.05,
                                letterSpacing: -2,
                              ),
                              children: [
                                TextSpan(
                                  text: ' AM',
                                  style: TextStyle(
                                    fontSize: 18,
                                    letterSpacing: 0,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Spacer(),
                          const Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Repeats every day',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                              _CardSwitch(),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            );
            return FittedBox(
              child: SizedBox(
                width: 345,
                height: 310,
                child: Stack(
                  children: [
                    card(
                      12,
                      -.065,
                      0xff151b42,
                      Icons.notifications_none,
                      'Submit assignment',
                      '9:00 PM',
                    ),
                    card(
                      62,
                      .045,
                      0xffccd8ff,
                      Icons.description_outlined,
                      'Weekly study plan',
                      'Pinned',
                    ),
                    card(
                      120,
                      0,
                      0xff4263eb,
                      Icons.alarm,
                      'Morning routine',
                      'Alarm',
                      alarm: true,
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}

class _CardSwitch extends StatelessWidget {
  const _CardSwitch();

  @override
  Widget build(BuildContext context) => Container(
    width: 48,
    height: 28,
    padding: const EdgeInsets.all(3),
    alignment: Alignment.centerRight,
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Container(
      width: 22,
      height: 22,
      decoration: const BoxDecoration(
        color: Color(0xff4263eb),
        shape: BoxShape.circle,
      ),
    ),
  );
}
