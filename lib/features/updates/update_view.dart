import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/links.dart';
import '../../core/palette.dart';
import '../../shared/controls.dart';
import '../../shared/legal_notice.dart';
import '../../shared/surface.dart';
import 'release.dart';
import 'updater.dart';

/// The launcher icon, from the same file Android uses.
class AppIcon extends StatelessWidget {
  const AppIcon(this.size, {super.key});
  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
    'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.webp',
    width: size,
    height: size,
    semanticLabel: 'Dayora app icon',
  );
}

/// Colour and symbol of a state. The text always says it as well.
extension UpdateLook on UpdatePhase {
  Tone get tone => switch (this) {
    UpdatePhase.upToDate || UpdatePhase.ready => Tone.success,
    UpdatePhase.available ||
    UpdatePhase.downloading ||
    UpdatePhase.verifying ||
    UpdatePhase.installing => Tone.info,
    UpdatePhase.failed => Tone.error,
    UpdatePhase.cancelled => Tone.warning,
    _ => Tone.neutral,
  };

  IconData get icon => switch (this) {
    UpdatePhase.upToDate => Icons.check_circle_outline,
    UpdatePhase.failed => Icons.error_outline,
    UpdatePhase.offline => Icons.cloud_off_outlined,
    UpdatePhase.unavailable => Icons.info_outline,
    _ => Icons.system_update_outlined,
  };
}

/// What the state means, the progress and the way out of a problem.
class UpdateProgress extends StatelessWidget {
  const UpdateProgress(this.updater, {super.key});
  final Updater updater;

  /// Whether there is anything to say. An empty column would leave a gap.
  static bool speaks(Updater updater) =>
      updater.phase == UpdatePhase.downloading ||
      updater.needsPermission ||
      updater.problem != null;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme.bodyMedium!
        .copyWith(color: p.body);
    final offer = updater.offer;
    final loading = updater.phase == UpdatePhase.downloading && offer != null;
    final done = loading ? updater.received / offer.size : 0.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 12,
      children: [
        if (loading) ...[
          LinearProgressIndicator(
            value: done,
            minHeight: 6,
            color: p.action,
            backgroundColor: p.track,
            borderRadius: BorderRadius.circular(3),
            semanticsLabel: 'Download',
            semanticsValue: '${(done * 100).round()}%',
          ),
          Text(
            '${megabytes(updater.received)} of ${megabytes(offer.size)}',
            style: text,
          ),
        ],
        if (updater.needsPermission)
          const InfoBox(
            'Android asks you to allow this first. In the settings, turn on “Allow from this source” for Dayora, then come back. Android still asks you before it installs anything.',
          )
        else if (updater.problem case final problem?)
          Semantics(
            liveRegion: true,
            child: Text(
              problem,
              style: updater.phase == UpdatePhase.failed
                  ? text.copyWith(color: p.error)
                  : text,
            ),
          ),
        if (updater.phase == UpdatePhase.failed && AppLinks.downloadPage != '')
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: ActionButton(
              'Open the download page',
              () => openExternalLink(context, AppLinks.downloadPage),
              kind: ActionKind.text,
            ),
          ),
      ],
    );
  }
}

/// What a release changes, as a plain list.
class ReleaseNotes extends StatelessWidget {
  const ReleaseNotes(this.release, {super.key});
  final Release release;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium!
        .copyWith(color: context.palette.body);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        for (final note in release.notes)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              ExcludeSemantics(child: Text('•', style: style)),
              Expanded(child: Text(note, style: style)),
            ],
          ),
      ],
    );
  }
}

/// Why this version matters. Null for an ordinary one.
String? _urgency(Updater updater) => switch (updater.priority) {
  Priority.optional => null,
  Priority.recommended => 'This update is recommended for everyone.',
  Priority.required when updater.offer!.reason == Cause.security => 'This update is needed to keep your account safe. Your notes and alarms keep working until you install it.',
  Priority.required => 'Dayora’s server needs this update to exchange changes. Until then sync is paused. Your notes, unsent changes and alarms stay on this device and keep working.',
};

/// The next step of the updater, or null while there is only waiting.
(String, VoidCallback)? updateStep(Updater updater) => switch (updater.phase) {
  UpdatePhase.verifying || UpdatePhase.installing => null,
  UpdatePhase.downloading => ('Cancel download', updater.cancelDownload),
  _ when updater.needsPermission => (
    'Open settings',
    () => unawaited(updater.openPermission()),
  ),
  _ when updater.installable => ('Install', () => unawaited(updater.install())),
  UpdatePhase.failed => ('Try again', () => unawaited(updater.download())),
  _ => ('Update now', () => unawaited(updater.download())),
};

class UpdateDialog extends StatelessWidget {
  const UpdateDialog(this.updater, {super.key});
  final Updater updater;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updater,
    builder: (context, _) {
      final release = updater.offer;
      if (release == null) return const SizedBox.shrink();
      final p = context.palette, t = Theme.of(context).textTheme;
      final phase = updater.phase, step = updateStep(updater);
      final quiet = t.bodyMedium!.copyWith(color: p.body);
      final running = phase == UpdatePhase.downloading;
      return DayDialog(
        // A check in the background is no news for this dialog.
        title: switch (phase) {
          UpdatePhase.downloading ||
          UpdatePhase.verifying ||
          UpdatePhase.ready ||
          UpdatePhase.installing ||
          UpdatePhase.cancelled ||
          UpdatePhase.failed => phase.label,
          _ => UpdatePhase.available.label,
        },
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: 16,
          children: [
            Row(
              spacing: 16,
              children: [
                const AppIcon(56),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Dayora ${release.name}', style: t.titleMedium),
                      Text(
                        'Installed: ${updater.installed!.name}',
                        style: quiet,
                      ),
                      Text(
                        'Download: ${megabytes(release.size)}',
                        style: quiet,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (_urgency(updater) case final urgency?)
              InfoBox(
                urgency,
                icon: updater.priority == Priority.required
                    ? Icons.priority_high
                    : Icons.info_outline,
              ),
            if (UpdateProgress.speaks(updater)) UpdateProgress(updater),
            if (release.notes.isNotEmpty) ...[
              const Caption('What’s new'),
              ReleaseNotes(release),
            ],
          ],
        ),
        actions: [
          QuietButton(running ? 'Hide' : 'Remind me later', () {
            if (updater.needsPermission) updater.declinePermission();
            Navigator.pop(context);
          }),
          if (step case (final label, final act))
            ActionButton(
              label,
              act,
              kind: running ? ActionKind.tonal : ActionKind.primary,
            )
          else
            ActionButton(phase.label, null, loading: true),
        ],
      );
    },
  );
}
