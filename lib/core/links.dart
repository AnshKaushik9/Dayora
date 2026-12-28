import 'package:flutter/foundation.dart';

/// Addresses outside the app. This is the only place to change them.
///
/// An empty address does not exist yet. Pages say so and never open anything in
/// its place. What to fill in before a release: docs/RELEASE_WORKFLOW.md.
abstract final class AppLinks {
  /// The website is a separate project. Nothing in the app needs it to work.
  static const websiteUrl = '';
  static const termsOfServiceUrl = '';
  static const privacyPolicyUrl = '';
  static const websiteDownloadUrl = '';

  static const githubProfileUrl = 'https://github.com/AnshKaushik9';

  /// The public repository of the app, without a slash at the end.
  static const repositoryUrl = 'https://github.com/AnshKaushik9/Dayora';

  /// The signed description of the newest release, and the key that proves it:
  /// a P-256 public key as Base64 of its SubjectPublicKeyInfo. The private key
  /// is neither in the repository nor in the app.
  ///
  /// A debug build never follows the real releases, it could not install them.
  /// It takes a test source from its build configuration instead.
  static const updateManifestUrl = kDebugMode
      ? String.fromEnvironment('DAYORA_TEST_UPDATE_MANIFEST_URL')
      : _releaseManifestUrl;
  static const updatePublicKey = kDebugMode
      ? String.fromEnvironment('DAYORA_TEST_UPDATE_PUBLIC_KEY')
      : _releasePublicKey;
  static const _releaseManifestUrl =
      'https://github.com/AnshKaushik9/Dayora/releases/latest/download/'
      'dayora-update.json';
  static const _releasePublicKey =
      'MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEKcP5YDOfpztCBmk6j7y5eiR5vbzi'
      'NtYEq0eDaGP1KFG3JBurrG6X9XDDVMlVwSRIAwRD2Dvp2D5BeNrMIePCqg==';

  /// Both pages exist, so the app can speak of an agreement.
  static const legalPages = termsOfServiceUrl != '' && privacyPolicyUrl != '';

  /// Where a person can get the app without the updater. Empty without one.
  static const downloadPage = repositoryUrl != ''
      ? '$repositoryUrl/releases/latest'
      : websiteDownloadUrl;
}
