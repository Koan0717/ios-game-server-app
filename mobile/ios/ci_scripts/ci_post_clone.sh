#!/bin/sh

# Fail this script if any subcommand fails.
set -e

# Navigate to the Flutter project directory (this repo keeps Flutter under mobile/).
cd "$CI_PRIMARY_REPOSITORY_PATH/mobile"

# Install Flutter SDK pinned to the same version as GitHub Actions CI.
FLUTTER_VERSION="3.50.0"
git clone https://github.com/flutter/flutter.git --depth 1 -b "$FLUTTER_VERSION" "$HOME/flutter"
export PATH="$PATH:$HOME/flutter/bin"

# Precache iOS artifacts and fetch Dart/Flutter packages.
flutter precache --ios
flutter pub get

# Install CocoaPods via Homebrew (skip auto-update to keep CI faster) and install pods.
HOMEBREW_NO_AUTO_UPDATE=1 brew install cocoapods
cd ios && pod install

# Generate Generated.xcconfig (FLUTTER_BUILD_NAME / FLUTTER_BUILD_NUMBER)
# to prevent CFBundleShortVersionString '$(FLUTTER_BUILD_NAME)' archive errors.
cd "$CI_PRIMARY_REPOSITORY_PATH/mobile"
flutter build ios --config-only --release

exit 0
