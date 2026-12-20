import 'package:dart_lints/src/rules/core/avoid_static_mapping.dart';
import 'package:test/test.dart';

import '../naming_fixture.dart';

/// Resolved, because the rule asks where the parameter and return types are
/// declared: a parsed AST cannot tell a package's `BookDto` from the SDK's
/// `Duration`.
const String _types = r'''
import 'dart:async';

class BookDto {
  BookDto(this.id);
  factory BookDto.fromEntity(BookEntity entity) => BookDto(entity.id);
  factory BookDto.fromJson(Map<String, Object?> json) =>
      BookDto(json['id']! as int);
  final int id;
  BookEntity toEntity() => BookEntity(id);
  Map<String, Object?> toJson() => <String, Object?>{'id': id};
}

class BookEntity {
  BookEntity(this.id);
  final int id;
}

enum BookFormat { epub, pdf }
''';

Future<Set<String>> _collectReported(String body) async {
  final String source = '$_types\n$body';
  return collectReportedNames(
    await NamingFixture().runResolved(AvoidStaticMapping(), source),
    source,
  );
}

void main() {
  test('[partition] a static mapping between two declared classes is '
      'reported, in either direction and under any mapping word', () async {
    expect(
      await _collectReported(r'''
class CatalogStore {
  static BookEntity _toEntity(BookDto dto) => BookEntity(dto.id);
  static BookDto toDto(BookEntity entity) => BookDto(entity.id);
  static BookEntity dtoToEntity(BookDto dto) => BookEntity(dto.id);
  static BookEntity? mapBook(BookDto? dto) =>
      dto == null ? null : BookEntity(dto.id);
  static BookEntity convert(BookDto dto) => BookEntity(dto.id);

  BookEntity load() => _toEntity(BookDto(1));
}
'''),
      <String>{'_toEntity', 'toDto', 'dtoToEntity', 'mapBook', 'convert'},
    );
  });

  test('[decision] moving the static out of its class is not a fix: a '
      'top-level function is reported too', () async {
    expect(
      await _collectReported(r'''
BookEntity _toEntity(BookDto dto) => BookEntity(dto.id);
BookEntity useIt() => _toEntity(BookDto(1));
'''),
      <String>{'_toEntity'},
    );
  });

  test('[partition] collections and futures are looked through', () async {
    expect(
      await _collectReported(r'''
class CatalogStore {
  static List<BookEntity> _toEntities(List<BookDto> dtos) =>
      <BookEntity>[for (final BookDto d in dtos) d.toEntity()];
  static Future<BookEntity> toEntityLater(Future<BookDto> dto) async =>
      (await dto).toEntity();

  List<BookEntity> load() => _toEntities(<BookDto>[]);
}
'''),
      <String>{'_toEntities', 'toEntityLater'},
    );
  });

  test('[partition] instance members, extensions and constructors are the '
      'fix, and are not reported', () async {
    expect(
      await _collectReported(r'''
extension BookEntityMapping on BookEntity {
  BookDto toDto() => BookDto(id);
}

class BookMapper {
  BookEntity toEntity(BookDto dto) => BookEntity(dto.id);
}
'''),
      isEmpty,
    );
  });

  test('[boundary] a type the code does not declare, an enum, the same '
      'class, or a name without a mapping word is not a mapping', () async {
    expect(
      await _collectReported(r'''
class CatalogStore {
  static double _toSeconds(Duration d) => d.inMilliseconds / 1000;
  static BookDto _fromJson(Map<String, Object?> json) => BookDto.fromJson(json);
  static BookFormat _toFormat(BookDto dto) => BookFormat.epub;
  static BookDto _toCopy(BookDto dto) => BookDto(dto.id);
  static BookEntity _create(BookDto dto) => BookEntity(dto.id);
  static BookEntity _toMerged(BookDto a, BookDto b) => BookEntity(a.id + b.id);

  void use() {
    _toSeconds(Duration.zero);
    _fromJson(<String, Object?>{});
    _toFormat(BookDto(1));
    _toCopy(BookDto(1));
    _create(BookDto(1));
    _toMerged(BookDto(1), BookDto(2));
  }
}
'''),
      isEmpty,
    );
  });

  test('[decision] an optional parameter beside the value does not hide a '
      'mapping', () async {
    expect(
      await _collectReported(r'''
class CatalogStore {
  static BookEntity _toEntity(BookDto dto, {int offset = 0}) =>
      BookEntity(dto.id + offset);

  BookEntity load() => _toEntity(BookDto(1));
}
'''),
      <String>{'_toEntity'},
    );
  });
}
