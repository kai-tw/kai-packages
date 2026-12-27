import 'dart_lints_config_exception.dart';

/// Reads the fields of one entry in a `mapList` option.
///
/// The config loader checks that each entry is a map, not what is in it, so an
/// entry's own fields are checked here: a missing or misspelled key is a
/// configuration fault naming the rule, never a rule that quietly checks less.
class OptionReader {
  OptionReader(this.entry, {required this.owner, required Set<String> keys}) {
    for (final String key in entry.keys) {
      if (!keys.contains(key)) {
        throw DartLintsConfigException(
          '$owner: unknown key "$key", expected ${keys.join(', ')}',
        );
      }
    }
  }

  final Map<String, Object?> entry;

  /// The rule and option the entry belongs to, for messages.
  final String owner;

  /// The non-empty list of strings under [key]. A single string is a list of
  /// one.
  List<String> readStrings(String key) {
    final Object? value = entry[key];
    if (value is String) {
      return <String>[value];
    }
    if (value is List<Object?> &&
        value.isNotEmpty &&
        value.every((Object? item) => item is String)) {
      return value.cast<String>().toList();
    }
    throw DartLintsConfigException(
      '$owner: "$key" must be a string or a non-empty list of strings',
    );
  }
}
