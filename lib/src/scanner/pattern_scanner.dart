import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../format.dart';

/// One suspicious line found by [PatternScanner].
final class ScanFinding {
  const ScanFinding({required this.path, required this.line, required this.label, required this.text});

  final String path;
  final int line;
  final String label;
  final String text;

  @override
  String toString() => sanitizeForTerminal('$path:$line  [$label]  $text');
}

/// What [PatternScanner] found, and the files it could not read as text.
final class ScanReport {
  const ScanReport({required this.findings, required this.binaries, required this.oversized});

  final List<ScanFinding> findings;
  final List<String> binaries;

  /// Text files over [PatternScanner.maxFileBytes], skipped to bound memory.
  final List<String> oversized;
}

/// A basic grep for text that deserves a human look. It is a first filter, not
/// a verdict: a clean result does not mean a repository is safe.
final class PatternScanner {
  const PatternScanner({this.maxFileBytes = defaultMaxFileBytes});

  static const defaultMaxFileBytes = 5 * 1024 * 1024;

  final int maxFileBytes;

  static final _rules = <(String, RegExp)>[
    (
      'pipe-to-shell',
      RegExp(
        r'(curl|wget|iwr|Invoke-WebRequest)\b[^\n]*\|\s*(sh|bash|zsh|iex|pwsh|powershell)\b',
        caseSensitive: false,
      ),
    ),
    (
      'obfuscation',
      RegExp(
        r'base64\s+(-d|--decode)|FromBase64String|\batob\(|-EncodedCommand|powershell[^\n]*\s-enc\b',
        caseSensitive: false,
      ),
    ),
    ('dynamic-execution', RegExp(r'\beval\b|\bexec\(|Invoke-Expression|\biex\b', caseSensitive: false)),
    ('destructive', RegExp(r'rm\s+-rf?\s+(/|~|\$HOME)|Remove-Item[^\n]*-Recurse[^\n]*-Force', caseSensitive: false)),
    ('secrets', RegExp(r'\.ssh\b|\.aws/credentials|id_rsa|\.npmrc|GITHUB_TOKEN|ANTHROPIC_API_KEY|\.env\b')),
    (
      'prompt-injection',
      RegExp(
        r'(ignore|disregard|forget)\s+(all\s+)?(the\s+)?(previous|prior|above)\s+instructions',
        caseSensitive: false,
      ),
    ),
    (
      'permissions',
      RegExp(r'^\s*(hooks|allowed-tools|permissions)\s*:|bypassPermissions|dangerously', caseSensitive: false),
    ),
    ('hidden-unicode', RegExp('[\u200b-\u200f\u202a-\u202e\u2066-\u2069\ufeff]')),
  ];

  /// Scans every text file under [directory]. Binary files cannot be grepped,
  /// so they are listed in [ScanReport.binaries] instead.
  Future<ScanReport> scan(String directory) async {
    final findings = <ScanFinding>[];
    final binaries = <String>[];
    final oversized = <String>[];

    await for (final entity in Directory(directory).list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;

      final path = p.split(p.relative(entity.path, from: directory)).join('/');
      if (await entity.length() > maxFileBytes) {
        oversized.add(path);
        continue;
      }

      final bytes = await entity.readAsBytes();
      if (bytes.contains(0)) {
        binaries.add(path);
        continue;
      }

      final lines = const LineSplitter().convert(utf8.decode(bytes, allowMalformed: true));

      for (var index = 0; index < lines.length; index++) {
        for (final (label, pattern) in _rules) {
          if (!pattern.hasMatch(lines[index])) continue;
          final text = lines[index].trim();
          findings.add(
            ScanFinding(
              path: path,
              line: index + 1,
              label: label,
              text: text.length <= 120 ? text : '${text.substring(0, 120)}…',
            ),
          );
        }
      }
    }

    findings.sort((a, b) => a.path.compareTo(b.path) != 0 ? a.path.compareTo(b.path) : a.line.compareTo(b.line));
    return ScanReport(findings: findings, binaries: binaries..sort(), oversized: oversized..sort());
  }
}
