// Pure-Dart static guard helper (UI-1) run by `flutter test` to enforce:
// 1. One-way import DAG in `lib/ui/widgets/poster_system.dart`.
// 2. Zero `ShaderMask`, `BackdropFilter`, `ImageFilter.blur`, `Opacity`, or
//    `AnimatedOpacity` saveLayer usage in `poster_system.dart` and UI-2/UI-3
//    migrated files.
// 3. Zero legacy ad-hoc `Card(`, full-page loaders, or custom empty/error boxes
//    in UI-2/UI-3 migrated files outside a documented allowlist.
import 'dart:io';

/// Source file input for static guard checks.
class PosterSourceFile {
  final String path;
  final String content;

  const PosterSourceFile({required this.path, required this.content});

  factory PosterSourceFile.fromFile(File file) => PosterSourceFile(
        path: file.path.replaceAll('\\', '/'),
        content: file.readAsStringSync(),
      );

  List<String> get lines => content.split('\n');
}

class PosterGuardViolation {
  final String file;
  final int line;
  final String rule;
  final String snippet;

  const PosterGuardViolation({
    required this.file,
    required this.line,
    required this.rule,
    required this.snippet,
  });

  @override
  String toString() => '$file:$line [$rule]: $snippet';
}

const String kPosterGuardExemptMarker = 'poster-guard-exempt:';
const String kPosterSystemPath = 'lib/ui/widgets/poster_system.dart';

final RegExp _importRe = RegExp(r'''^\s*import\s+['"]([^'"]+)['"]''');
final RegExp _forbiddenLayerRe = RegExp(
  r'\b(ShaderMask|BackdropFilter|ImageFilter\.blur|Opacity|AnimatedOpacity|SliverOpacity)\s*\(',
);
final RegExp _legacyCardRe = RegExp(r'\bCard\s*\(');
final RegExp _legacyLoaderRe = RegExp(r'\bCircularProgressIndicator\s*\(');
final RegExp _legacyEmptyErrorBoxRe = RegExp(r'\b(EmptyState|ErrorBox|ErrorState|ErrorView)\s*\(');
final RegExp _hardcodedAssetPathRe = RegExp(r'''['"][^'"]*assets/[^'"]*['"]''');
final RegExp _hardcodedAssetLoaderRe = RegExp(r'\b(Image\.asset|AssetImage)\s*\(');
final RegExp _colorFilteredRe = RegExp(r'\bColorFiltered\s*\(');

const Set<String> _allowedPosterImports = {
  'package:flutter/material.dart',
  'package:material_ui/material_ui.dart',
  '../theme.dart',
  '../../core/theme.dart',
  'package:church_portal/core/theme.dart',
  'package:church_portal/ui/theme.dart',
  '../occasion_theme.dart',
  '../../domain/occasion_theme.dart',
  'package:church_portal/domain/occasion_theme.dart',
  'package:church_portal/ui/occasion_theme.dart',
};

/// Allowed import URIs for `lib/ui/widgets/poster_system.dart`.
bool isAllowedPosterSystemImport(Uri uri) =>
    uri.scheme == 'dart' || _allowedPosterImports.contains(uri.toString());

bool _isCommentOrExempt(List<String> lines, int index) {
  final line = lines[index];
  return line.trimLeft().startsWith('//') || line.contains(kPosterGuardExemptMarker);
}

/// Checks that [file] of `poster_system.dart` only imports allowed targets.
List<PosterGuardViolation> checkPosterSystemImports(PosterSourceFile file) {
  final violations = <PosterGuardViolation>[];
  final lines = file.lines;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.trimLeft().startsWith('//')) continue;
    final match = _importRe.firstMatch(line);
    if (match == null) continue;
    final uri = Uri.parse(match.group(1)!);
    if (!isAllowedPosterSystemImport(uri)) {
      violations.add(PosterGuardViolation(
        file: file.path,
        line: i + 1,
        rule: 'forbidden-import',
        snippet: line.trim(),
      ));
    }
  }
  return violations;
}

/// Checks that [file] does not use `ShaderMask`, `BackdropFilter`,
/// `ImageFilter.blur`, `Opacity`, or `AnimatedOpacity` outside comments or
/// `poster-guard-exempt:` lines.
List<PosterGuardViolation> checkNoForbiddenLayers(PosterSourceFile file) {
  final violations = <PosterGuardViolation>[];
  final lines = file.lines;
  for (var i = 0; i < lines.length; i++) {
    if (_isCommentOrExempt(lines, i)) continue;
    final line = lines[i];
    final match = _forbiddenLayerRe.firstMatch(line);
    if (match != null) {
      violations.add(PosterGuardViolation(
        file: file.path,
        line: i + 1,
        rule: 'forbidden-layer:${match.group(1)}',
        snippet: line.trim(),
      ));
    }
  }
  return violations;
}

/// Checks a UI-2/UI-3 migrated [file] for forbidden saveLayers plus legacy
/// ad-hoc `Card(`, full-page loaders, or custom empty/error boxes outside
/// [allowlist].
List<PosterGuardViolation> checkMigratedFile(
  PosterSourceFile file, {
  Set<String> allowlist = const {},
}) {
  final normalizedPath = file.path.replaceAll('\\', '/');
  final violations = <PosterGuardViolation>[
    ...checkNoForbiddenLayers(file),
  ];
  if (allowlist.contains(normalizedPath)) return violations;

  final lines = file.lines;
  for (var i = 0; i < lines.length; i++) {
    if (_isCommentOrExempt(lines, i)) continue;
    _collectLegacyViolations(file, i, violations);
  }
  return violations;
}

void _collectLegacyViolations(
  PosterSourceFile file,
  int lineIndex,
  List<PosterGuardViolation> out,
) {
  final path = file.path.replaceAll('\\', '/');
  final lineNumber = lineIndex + 1;
  final line = file.lines[lineIndex];
  if (_legacyCardRe.hasMatch(line)) {
    out.add(PosterGuardViolation(file: path, line: lineNumber, rule: 'legacy-card', snippet: line.trim()));
  }
  if (_legacyLoaderRe.hasMatch(line)) {
    out.add(PosterGuardViolation(file: path, line: lineNumber, rule: 'legacy-loader', snippet: line.trim()));
  }
  final boxMatch = _legacyEmptyErrorBoxRe.firstMatch(line);
  if (boxMatch != null) {
    out.add(PosterGuardViolation(
      file: path,
      line: lineNumber,
      rule: 'legacy-state-box:${boxMatch.group(1)}',
      snippet: line.trim(),
    ));
  }
}

/// Checks that [file] (`poster_system.dart`) has zero hardcoded `assets/`
/// paths, zero `Image.asset`/`AssetImage` loaders, and zero `ColorFiltered`
/// grading primitives.
List<PosterGuardViolation> checkPosterSystemPurity(PosterSourceFile file) {
  final violations = <PosterGuardViolation>[];
  final lines = file.lines;
  for (var i = 0; i < lines.length; i++) {
    if (_isCommentOrExempt(lines, i)) continue;
    _collectPurityViolations(file, i, violations);
  }
  return violations;
}

void _collectPurityViolations(
  PosterSourceFile file,
  int lineIndex,
  List<PosterGuardViolation> out,
) {
  final path = file.path.replaceAll('\\', '/');
  final lineNumber = lineIndex + 1;
  final line = file.lines[lineIndex];
  if (_hardcodedAssetPathRe.hasMatch(line)) {
    out.add(PosterGuardViolation(
      file: path,
      line: lineNumber,
      rule: 'hardcoded-asset-path',
      snippet: line.trim(),
    ));
  }
  if (_hardcodedAssetLoaderRe.hasMatch(line)) {
    out.add(PosterGuardViolation(
      file: path,
      line: lineNumber,
      rule: 'hardcoded-asset-loader',
      snippet: line.trim(),
    ));
  }
  if (_colorFilteredRe.hasMatch(line)) {
    out.add(PosterGuardViolation(
      file: path,
      line: lineNumber,
      rule: 'forbidden-color-filter',
      snippet: line.trim(),
    ));
  }
}

/// Audits `lib/ui/widgets/poster_system.dart` on disk for DAG imports,
/// forbidden layer widgets, and zero hardcoded assets / ColorFiltered.
List<PosterGuardViolation> auditPosterSystemFile([File? target]) {
  final source = PosterSourceFile.fromFile(target ?? File(kPosterSystemPath));
  return [
    ...checkPosterSystemImports(source),
    ...checkNoForbiddenLayers(source),
    ...checkPosterSystemPurity(source),
  ];
}

/// Audits a list of UI-2/UI-3 migrated files on disk.
List<PosterGuardViolation> auditMigratedFiles(
  Iterable<File> files, {
  Set<String> allowlist = const {},
}) =>
    [
      for (final file in files)
        ...checkMigratedFile(PosterSourceFile.fromFile(file), allowlist: allowlist),
    ];
