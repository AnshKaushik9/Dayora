import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/links.dart';
import '../../core/palette.dart';
import '../../shared/controls.dart';
import '../../shared/layout.dart';
import '../../shared/legal_notice.dart';
import '../../shared/surface.dart';
import '../synchronization/sync_status.dart';
import 'update_prompt.dart';
import 'update_view.dart';
import 'updater.dart';

/// The entry in Settings. It says when a new version waits.
class AboutRow extends ConsumerWidget {
  const AboutRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updater = ref.watch(updaterProvider);
    return ListenableBuilder(
      listenable: updater,
      builder: (context, _) => RowTile(
        title: 'About Dayora',
        icon: Icons.info_outline,
        iconColor: context.palette.action,
        subtitle: 'Version, updates and legal information',
        trailing: updater.offer != null && updater.supported
            ? const Pill('Update', tone: Tone.info)
            : null,
        onTap: () => context.go('/settings/about'),
      ),
    );
  }
}

class AboutPage extends ConsumerWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updater = ref.watch(updaterProvider);
    return ListenableBuilder(
      listenable: updater,
      builder: (context, _) => _page(context, updater),
    );
  }

  Widget _page(BuildContext context, Updater updater) {
    final p = context.palette, t = Theme.of(context).textTheme;
    final quiet = t.bodyMedium!.copyWith(color: p.body);
    final phase = updater.phase, offer = updater.offer;
    final step = offer != null && updater.supported
        ? updateStep(updater)
        : null;
    Widget link(String title, IconData icon, String address) => RowTile(
      title: title,
      icon: icon,
      iconColor: p.action,
      trailing: address.isEmpty ? const Pill('Not available yet') : null,
      onTap: address.isEmpty ? null : () => openExternalLink(context, address),
    );
    return DayPage('About Dayora', [
      SurfaceCard(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 4,
            children: [
              const Center(child: AppIcon(72)),
              const SizedBox(height: 4),
              Text('Dayora', textAlign: TextAlign.center, style: t.titleLarge),
              Text(
                switch (updater.installed) {
                  final installed? =>
                    'Version ${installed.name} (${installed.code})',
                  null => 'Version unknown',
                },
                textAlign: TextAlign.center,
                style: quiet,
              ),
            ],
          ),
        ),
      ),
      const Caption('Updates'),
      SurfaceCard(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Row(
                spacing: 12,
                children: [
                  IconTile(phase.icon, tone: phase.tone),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Semantics(
                          liveRegion: true,
                          child: Text(phase.label, style: t.titleMedium),
                        ),
                        if (offer != null)
                          Text(
                            'Dayora ${offer.name} · ${megabytes(offer.size)}',
                            style: quiet,
                          ),
                        if (updater.checked case final checked?)
                          Text(
                            'Last checked: ${momentOf(context, checked)}',
                            style: quiet,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (UpdateProgress.speaks(updater)) UpdateProgress(updater),
              if (step case (final label, final act))
                ActionButton(
                  label,
                  act,
                  kind: phase == UpdatePhase.downloading
                      ? ActionKind.tonal
                      : ActionKind.primary,
                ),
              if (phase != UpdatePhase.downloading)
                ActionButton(
                  phase == UpdatePhase.checking
                      ? phase.label
                      : 'Check for updates',
                  phase.busy
                      ? null
                      : () => unawaited(updater.check(manual: true)),
                  loading: phase == UpdatePhase.checking,
                  kind: ActionKind.tonal,
                  icon: phase == UpdatePhase.checking ? null : Icons.refresh,
                ),
            ],
          ),
        ),
      ),
      GroupCard([
        if (offer != null && updater.supported)
          RowTile(
            title: 'What’s new',
            subtitle: 'Changes in Dayora ${offer.name}',
            icon: Icons.auto_awesome_outlined,
            iconColor: p.action,
            onTap: () => showUpdate(context, updater),
          ),
        if (AppLinks.repositoryUrl != '')
          link('GitHub repository', Icons.code, AppLinks.repositoryUrl),
        if (AppLinks.websiteUrl != '')
          link('Website', Icons.public, AppLinks.websiteUrl),
        link(
          'Privacy Policy',
          Icons.privacy_tip_outlined,
          AppLinks.privacyPolicyUrl,
        ),
        link(
          'Terms of Service',
          Icons.description_outlined,
          AppLinks.termsOfServiceUrl,
        ),
      ]),
    ], onBack: () => context.pop());
  }
}
