import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';

/// The name token of the type a top-level declaration introduces.
class DeclaredTypeName {
  const DeclaredTypeName();

  /// [node]'s name, or null when it declares no type of its own: a function,
  /// a variable, a typedef or an extension.
  Token? read(CompilationUnitMember node) => switch (node) {
    ClassDeclaration() => node.namePart.typeName,
    ClassTypeAlias() => node.name,
    EnumDeclaration() => node.namePart.typeName,
    MixinDeclaration() => node.name,
    ExtensionTypeDeclaration() => node.namePart.typeName,
    _ => null,
  };
}
