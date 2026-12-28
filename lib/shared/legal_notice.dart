import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/failures.dart';
import '../core/links.dart';
import '../core/palette.dart';
import '../core/tokens.dart';
import 'surface.dart';

/// Opens an address of [AppLinks] in the browser.
Future<void> openExternalLink(BuildContext context, String address) async {
  final host = ScaffoldMessenger.of(context);
  final uri = Uri.tryParse(address);
  if (address.isEmpty) {
    return showNotice(host, 'This page will be available soon.');
  }
  var opened = false;
  try {
    opened =
        uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (error) {
    reportFailure('external link', error);
  }
  if (!opened) showNotice(host, 'Couldn’t open this link. Please try again.');
}

/// Blue for links in running text, readable on the page and on its cards.
Color _linkBlue(Palette p) => switch (p) {
  Palette.light || Palette.pink => const Color(0xff4263eb),
  Palette.dark || Palette.lemon => const Color(0xff91a7ff),
  Palette.indigo => const Color(0xffa8d4ff),
};

Color _heartRed(Palette p) => switch (p) {
  Palette.light || Palette.pink => const Color(0xffe03131),
  Palette.dark || Palette.lemon => const Color(0xffff5c5c),
  Palette.indigo => const Color(0xffff8a8a),
};

/// The agreement below the sign-in pages and at the end of Settings. As long as
/// the two pages do not exist, nobody is said to agree to them.
class LegalNotice extends StatefulWidget {
  const LegalNotice({super.key});

  @override
  State<LegalNotice> createState() => _LegalNoticeState();
}

class _LegalNoticeState extends State<LegalNotice> {
  late final _terms = TapGestureRecognizer()
    ..onTap = () => openExternalLink(context, AppLinks.termsOfServiceUrl);
  late final _privacy = TapGestureRecognizer()
    ..onTap = () => openExternalLink(context, AppLinks.privacyPolicyUrl);

  @override
  void dispose() {
    _terms.dispose();
    _privacy.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final style = Theme.of(context).textTheme.rowDetail
        .copyWith(color: p.muted, height: 1.6);
    if (!AppLinks.legalPages) {
      return Text(
        'Our Terms of Service and Privacy Policy will be available soon.',
        textAlign: TextAlign.center,
        style: style,
      );
    }
    final blue = _linkBlue(p);
    final link = TextStyle(
      color: blue,
      decoration: TextDecoration.underline,
      decorationColor: blue,
    );
    return Text.rich(
      TextSpan(
        text: 'By continuing, you agree to our ',
        children: [
          TextSpan(text: 'Terms of Service', style: link, recognizer: _terms),
          const TextSpan(text: ' and '),
          TextSpan(text: 'Privacy Policy', style: link, recognizer: _privacy),
          const TextSpan(text: '.'),
        ],
      ),
      textAlign: TextAlign.center,
      style: style,
    );
  }
}

/// Last lines of Settings. They scroll with the page.
class SettingsFooter extends StatefulWidget {
  const SettingsFooter({super.key});

  @override
  State<SettingsFooter> createState() => _SettingsFooterState();
}

class _SettingsFooterState extends State<SettingsFooter> {
  late final _profile = TapGestureRecognizer()
    ..onTap = () => openExternalLink(context, AppLinks.githubProfileUrl);

  @override
  void dispose() {
    _profile.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      // With the spacing of the page this is 28 above and below.
      padding: const EdgeInsets.only(top: 16, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Text.rich(
            TextSpan(
              text: 'Made by ',
              children: [
                TextSpan(
                  text: 'Ansh',
                  style: TextStyle(
                    color: _linkBlue(p),
                    fontWeight: FontWeight.w600,
                  ),
                  recognizer: _profile,
                ),
                const TextSpan(text: ' with '),
                WidgetSpan(
                  alignment: PlaceholderAlignment.baseline,
                  baseline: TextBaseline.alphabetic,
                  child: Icon(
                    Icons.favorite,
                    size: 13,
                    color: _heartRed(p),
                    semanticLabel: 'love',
                  ),
                ),
              ],
            ),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium!
                .copyWith(color: p.muted),
          ),
          const LegalNotice(),
        ],
      ),
    );
  }
}
