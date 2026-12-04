########################### Development ###########################
dev:
	fvm flutter run


########################### Dependency Management ###########################
get-dependencies:
	fvm flutter pub get

upgrade-dependencies:
	fvm flutter pub upgrade --major-versions

########################### Code Quality ###########################
format:
	fvm dart fix --apply --code=directives_ordering && fvm dart format lib test

analyze:
	fvm flutter analyze

fix:
	fvm dart fix --apply

########################### Build APKs ###########################
build-android:
	fvm flutter clean && fvm flutter build apk && open build/app/outputs/flutter-apk/

########################### Build Signed App Bundles ###########################
signed-android:
	fvm flutter clean && fvm flutter build appbundle && open build/app/outputs/bundle/release/

signed-ios:
	fvm flutter clean && fvm flutter build ipa && open build/ios/ipa/

########################### Launcher Icons and Splash Screen ###########################
update-launcher-icons:
	fvm dart run flutter_launcher_icons

update-splash-screen:
	fvm dart run flutter_native_splash:create

########################### Code Generation ###########################
# Generates code for Drift (database) and MobX (stores)
update-stores:
	fvm dart run build_runner build

########################### Versioning ###########################
version-major:
	fvm dart pub global run cider bump major --bump-build

version-minor:
	fvm dart pub global run cider bump minor --bump-build

version-patch:
	fvm dart pub global run cider bump patch --bump-build
