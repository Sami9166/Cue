# Cue local copy of flutter_rhwp 2026.6.2 (MIT, see LICENSE)

Why: cargokit/gradle/plugin.gradle called `project.exec {}`, which Gradle 9 removed,
so `flutter build apk` failed with "Could not find method exec()".

Change: CargoKitBuildTask gets `@Inject abstract ExecOperations getExecOperations()`
and calls `execOperations.exec {}` instead of `project.exec {}`.
Also: the compile SDK number is read with a regex, because AGP reports `android-37.0`
for compileSdk 37 and the original `substring(8) as int` failed on "37.0".
`example/`, `test/`, `test_driver/` were left out.

Used through `dependency_overrides: flutter_rhwp: path: third_party/flutter_rhwp` in pubspec.yaml.
Remove this folder and the override once upstream fixes cargokit for Gradle 9.
