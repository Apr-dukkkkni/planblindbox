import 'mod_package_models.dart';

/// Validated, immutable V1 theme data.
///
/// This payload is deliberately framework-neutral: it contains only color
/// tokens and never imports Flutter or executable UI definitions.
class ThemePackagePayload extends ModPackagePayload {
  ThemePackagePayload._(Map<String, String> tokens)
    : tokens = Map<String, String>.unmodifiable(tokens);

  static const int currentSchemaVersion = 1;

  static const List<String> tokenNames = <String>[
    'canvas',
    'surface',
    'inputSurface',
    'forest',
    'deepForest',
    'leaf',
    'paleGreen',
    'ink',
    'muted',
    'amber',
    'paleAmber',
    'rose',
    'paleRose',
    'border',
  ];

  static final Set<String> _tokenNameSet = Set<String>.unmodifiable(tokenNames);

  static final RegExp _hexColorPattern = RegExp(r'^#[0-9A-Fa-f]{6}$');

  /// Exact immutable color-token inventory required by Theme Profile V1.
  final Map<String, String> tokens;

  /// Parses and validates a serialized Theme Profile V1 payload.
  ///
  /// The common strict JSON reader is used by the handler before this method,
  /// so duplicate JSON object keys are rejected before a Map is constructed.
  factory ThemePackagePayload.fromJson(Object? value) {
    if (value is! Map<String, dynamic> ||
        !_hasExactKeys(value, const {'schemaVersion', 'tokens'})) {
      throw const FormatException('主题文档必须且只能包含 schemaVersion 和 tokens');
    }

    final schemaVersion = value['schemaVersion'];
    if (schemaVersion is! int || schemaVersion != currentSchemaVersion) {
      throw const FormatException('主题 schemaVersion 必须为整数 1');
    }

    final rawTokens = value['tokens'];
    if (rawTokens is! Map<String, dynamic> ||
        !_hasExactKeys(rawTokens, _tokenNameSet)) {
      throw const FormatException('主题 tokens 必须完整且只能包含规定的 14 个令牌');
    }

    final tokens = <String, String>{};
    for (final tokenName in tokenNames) {
      final rawColor = rawTokens[tokenName];
      if (rawColor is! String || !_hexColorPattern.hasMatch(rawColor)) {
        throw FormatException('主题颜色令牌 $tokenName 必须使用 #RRGGBB 格式');
      }
      tokens[tokenName] = rawColor.toUpperCase();
    }

    return ThemePackagePayload._(tokens);
  }

  static bool _hasExactKeys(Map<String, dynamic> value, Set<String> expected) {
    if (value.length != expected.length) return false;
    return value.keys.toSet().containsAll(expected);
  }

  @override
  Set<String> get requiredCapabilitiesToEnable => const <String>{};

  @override
  Map<String, dynamic> toJson() => Map<String, dynamic>.unmodifiable({
    'schemaVersion': currentSchemaVersion,
    'tokens': Map<String, String>.unmodifiable(tokens),
  });
}
