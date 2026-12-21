// Pure-Dart static guard helper (UI-1) run by `flutter test` to enforce:
// 1. One-way import DAG in `lib/ui/widgets/poster_system.dart`.
// 2. Zero `ShaderMask`, `BackdropFilter`, or `Opacity` saveLayer usage in
//    `poster_system.dart` and UI-2/UI-3 migrated files.
// 3. Zero legacy ad-hoc `Card(`, full-page loaders, or custom empty/error boxes
//    in UI-2/UI-3 migrated files outside a documented allowlist.
import 'dart:io';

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

final RegExp _importRe = RegExp(r'''^\s*import\s+['"]([^'"]+)['"]''');
final RegExp _forbiddenLayerRe = RegExp(r'\b(ShaderMask|BackdropFilter|Opacity|AnimatedOpacity|SliverOpacity)\s*\(');
final RegExp _legacyCardRe = RegExp(r'\bCard\s*\(');
final RegExp _legacyLoaderRe = RegExp(r'\bCircularProgressIndicator\s*\(');
final RegExp _legacyEmptyErrorBoxRe = RegExp(r'\b(EmptyState|ErrorBox|ErrorState|ErrorView)\s*\(');

/// Allowed import URIs for `lib/ui/widgets/poster_system.dart`.
bool isAllowedPosterSystemImport(String uri) {
  if (uri.startsWith('dart:')) return true;
  if (uri == 'package:flutter/material.dart' || uri == 'package:material_ui/material_ui.dart') {
    return true;
  }
  const allowedLocal = {
    '../theme.dart',
    '../../core/theme.dart',
    'package:church_portal/core/theme.dart',
    'package:church_portal/ui/theme.dart',
    '../occasion_theme.dart',
    '../../domain/occasion_theme.dart',
    'package:church_portal/domain/occasion_theme.dart',
    'package:church_portal/ui/occasion_theme.dart',
  };
  return allowedLocal.contains(uri);
}

bool _isCommentOrExempt(String line) {
  final trimmed = line.trimLeft();
  return trimmed.startsWith('//') || line.contains(kPosterGuardExemptMarker);
}

/// Checks that [source] of `poster_system.dart` only imports allowed targets.
List<PosterGuardViolation> checkPosterSystemImports(
  String source, {
  String path = 'lib/ui/widgets/poster_system.dart',
}) {
  final violations = <PosterGuardViolation>[];
  final lines = source.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.trimLeft().startsWith('//')) continue;
    final match = _importRe.firstMatch(line);
    if (match == null) continue;
    final uri = match.group(1)!;
    if (!isAllowedPosterSystemImport(uri)) {
      violations.add(PosterGuardViolation(
        file: path,
        line: i + 1,
        rule: 'forbidden-import',
        snippet: line.trim(),
      ));
    }
  }
  return violations;
}

/// Checks that [source] does not use `ShaderMask`, `BackdropFilter`, or
/// `Opacity` saveLayer widgets outside comments or `poster-guard-exempt:` lines.
List<PosterGuardViolation> checkNoForbiddenLayers(
  String source, {
  required String path,
}) {
  final violations = <PosterGuardViolation>[];
  final lines = source.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (_isCommentOrExempt(line)) continue;
    final match = _forbiddenLayerRe.firstMatch(line);
    if (match != null) {
      violations.add(PosterGuardViolation(
        file: path,
        line: i + 1,
        rule: 'forbidden-layer:${match.group(1)}',
        snippet: line.trim(),
      ));
    }
  }
  return violations;
}

/// Checks a UI-2/UI-3 migrated file for forbidden saveLayers plus legacy ad-hoc
/// `Card(`, full-page loaders, or custom empty/error boxes outside [allowlist].
List<PosterGuardViolation> checkMigratedFile(
  String source, {
  required String path,
  Set<String> allowlist = const {},
}) {
  final normalizedPath = path.replaceAll('\\', '/');
  final violations = <PosterGuardViolation>[
    ...checkNoForbiddenLayers(source, path: normalizedPath),
  ];
  if (allowlist.contains(normalizedPath)) return violations;

  final lines = source.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (_isCommentOrExempt(line)) continue;
    if (_legacyCardRe.hasMatch(line)) {
      violations.add(PosterGuardViolation(
        file: normalizedPath,
        line: i + 1,
        rule: 'legacy-card',
        snippet: line.trim(),
      ));
    }
    if (_legacyLoaderRe.hasMatch(line)) {
      violations.add(PosterGuardViolation(
        file: normalizedPath,
        line: i + 1,
        rule: 'legacy-loader',
        snippet: line.trim(),
      ));
    }
    final boxMatch = _legacyEmptyErrorBoxRe.firstMatch(line);
    if (boxMatch != null) {
      violations.add(PosterGuardViolation(
        file: normalizedPath,
        line: i + 1,
        rule: 'legacy-state-box:${boxMatch.group(1)}',
        snippet: line.trim(),
      ));
    }
  }
  return violations;
}

/// Audits `lib/ui/widgets/poster_system.dart` on disk for DAG imports and
/// forbidden layer widgets.
List<PosterGuardViolation> auditPosterSystemFile({
  String path = 'lib/ui/widgets/poster_system.dart',
}) {
  final source = File(path).readAsStringSync();
  return [
    ...checkPosterSystemImports(source, path: path),
    ...checkNoForbiddenLayers(source, path: path),
  ];
}

/// Audits a list of UI-2/UI-3 migrated files on disk.
List<PosterGuardViolation> auditMigratedFiles(
  Iterable<String> paths, {
  Set<String> allowlist = const {},
}) {
  final violations = <PosterGuardViolation>[];
  for (final path in paths) {
    final source = File(path).readAsStringSync();
    violations.addAll(checkMigratedFile(source, path: path, allowlist: allowlist));
  }
  return violations;
}
