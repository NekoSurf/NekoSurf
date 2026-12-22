#!/bin/zsh

# Fail this script if any subcommand fails.
set -e

# The default execution directory of this script is the ci_scripts directory.
cd $CI_PRIMARY_REPOSITORY_PATH # change working directory to the root of your cloned repo.

# Install Flutter using git, the version CI uses (FLUTTER_VERSION in
# .github/workflows/checks.yml and _build.yml) rather than whatever stable is.
git clone https://github.com/flutter/flutter.git --depth 1 -b 3.47.9 $HOME/flutter
export PATH="$PATH:$HOME/flutter/bin"

# Install Flutter artifacts for iOS (--ios), or macOS (--macos) platforms.
flutter precache --ios

# Install Flutter dependencies.
flutter pub get

# Regenerate iOS build settings and generated Swift package manifests.
# This avoids stale/default deployment targets (e.g. 13.0) in
# FlutterGeneratedPluginSwiftPackage when Xcode Cloud archives directly.
#
# Xcode Cloud numbers each build itself, and TestFlight shows that number.
# Prepare Release predicts it and writes it into pubspec.yaml and the tag, and
# the app's update check and the TestFlight Status action go by the tag's. If
# the two differ (Xcode Cloud skipped a run, or ran something else), the
# build would carry another release's number, so stop instead of uploading.
# A release is built from main when Xcode Cloud doesn't know its tag (see
# .github/scripts/start_xcode_cloud.py), so the same goes for main.
PUBSPEC_BUILD=$(sed -nE 's/^version: .*\+([0-9]+)$/\1/p' pubspec.yaml)
if [[ ( -n "$CI_TAG" || "$CI_BRANCH" == "main" ) && -n "$CI_BUILD_NUMBER" && "$CI_BUILD_NUMBER" != "$PUBSPEC_BUILD" ]]; then
  echo "error: Xcode Cloud build number $CI_BUILD_NUMBER isn't the release's (${CI_TAG:-$CI_BRANCH}, build $PUBSPEC_BUILD)."
  echo "error: Set Xcode Cloud's Next Build Number to $PUBSPEC_BUILD (App Store Connect → Xcode Cloud → Settings → Build Number) and start this build again."
  exit 1
fi
flutter build ios --config-only --no-codesign ${CI_BUILD_NUMBER:+--build-number=$CI_BUILD_NUMBER}

exit 0