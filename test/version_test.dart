import 'dart:io';

import 'package:arcana_ebook_reader/version.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('appVersion equals the version in pubspec.yaml', () {
    // flutter test runs from the package root.
    final String pubspec = File('pubspec.yaml').readAsStringSync();
    final RegExpMatch? match = RegExp(
      r'^version:\s*(\S+)\s*$',
      multiLine: true,
    ).firstMatch(pubspec);

    expect(match, isNotNull, reason: 'pubspec.yaml has no version: line');
    expect(appVersion, match!.group(1));
  });

  test('appVersion is a name and a build number', () {
    expect(appVersion, matches(RegExp(r'^\d+\.\d+\.\d+\+\d+$')));
  });
}
