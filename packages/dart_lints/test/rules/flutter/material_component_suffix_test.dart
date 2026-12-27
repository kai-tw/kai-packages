import 'package:dart_lints/src/lint_rule_base.dart';
import 'package:dart_lints/src/rules/flutter/material_component.dart';
import 'package:dart_lints/src/rules/flutter/material_component_suffix.dart';
import 'package:test/test.dart';

import '../naming_fixture.dart';

/// Stand-ins for Flutter's bases; the rule matches them by name.
const String _framework = r'''
abstract class Widget {}
abstract class StatelessWidget extends Widget {}
abstract class StatefulWidget extends Widget {}
abstract class State<T extends StatefulWidget> {}
''';

Future<List<LintViolation>> _run(String source) =>
    NamingFixture().runResolved(MaterialComponentSuffix(), source);

Future<Set<String>> _collectReported(String classes) async {
  final String source = '$_framework$classes';
  return collectReportedNames(await _run(source), source);
}

void main() {
  // One source for the whole table: each case costs a full analysis.
  test('[partition] every component type: its subclass ends in the suffix, '
      'and an unrelated class does not', () async {
    final StringBuffer classes = StringBuffer();
    final Set<String> expected = <String>{};
    for (final MaterialComponent component in MaterialComponent.values) {
      final String suffix = component.suffix;
      classes.writeln('class Other$suffix extends StatelessWidget {}');
      if (component.isExclusive) {
        expected.add('Other$suffix');
      }
      for (final String type in component.types) {
        classes
          ..writeln('class $type extends StatelessWidget {}')
          ..writeln('class Good$type$suffix extends $type {}')
          ..writeln('class Bad${type}Thing extends $type {}');
        expected.add('Bad${type}Thing');
        // The stand-in is not Flutter's, so its own name is reported too.
        if (component.isExclusive && component.matches(type)) {
          expected.add(type);
        }
      }
    }
    expect(await _collectReported('$classes'), expected);
  });

  test('[partition] a plain class and a private class are reported', () async {
    expect(
      await _collectReported('''
class LanternBuilder {}
class _LanternButton extends StatefulWidget {}
'''),
      <String>{'LanternBuilder', '_LanternButton'},
    );
  });

  group('a widget that builds a component', () {
    const String widgets = '''
class AlertDialog extends StatelessWidget {}
class Wrapper extends StatelessWidget {
  Wrapper({this.child, this.builder, this.trailing});
  final Widget? child;
  final Widget Function()? builder;
  final Widget? trailing;
}
class Plain extends StatelessWidget {}
''';

    test('[partition] may take the suffix, however the component is '
        'returned', () async {
      expect(
        await _collectReported('''
$widgets
class BareDialog extends StatelessWidget {
  Widget build() => AlertDialog();
}
class ChildDialog extends StatelessWidget {
  Widget build() {
    return Wrapper(child: Wrapper(builder: () => AlertDialog()));
  }
}
class BranchDialog extends StatelessWidget {
  Widget build(bool a) => a ? Plain() : (AlertDialog());
}
class FallbackDialog extends StatelessWidget {
  Widget build(Widget? a) => a ?? AlertDialog();
}
class SwitchDialog extends StatelessWidget {
  Widget build(bool a) => switch (a) { true => AlertDialog(), _ => Plain() };
}
class LocalDialog extends StatelessWidget {
  Widget build() {
    final Widget result = AlertDialog();
    return result;
  }
}
class AssignedDialog extends StatelessWidget {
  Widget build(bool a) {
    Widget result = Plain();
    if (a) {
      result = AlertDialog();
    }
    return result;
  }
}
class HelperDialog extends StatelessWidget {
  Widget build() => _buildIt();
  Widget _buildIt() => AlertDialog();
}
class NestedDialog extends StatelessWidget {
  Widget build() => BareDialog();
}
class StatefulDialog extends StatefulWidget {}
class _StatefulDialogState extends State<StatefulDialog> {
  Widget build() => AlertDialog();
}
'''),
        <String>{'AlertDialog'},
      );
    });

    test('[boundary] may not when the component is only a part, is in a '
        'closure or another method, or is a different component', () async {
      expect(
        await _collectReported('''
$widgets
class PartDialog extends StatelessWidget {
  Widget build() => Wrapper(trailing: AlertDialog(), child: Plain());
}
class UnusedDialog extends StatelessWidget {
  Widget build() {
    final Widget part = AlertDialog();
    return Wrapper(trailing: part);
  }
}
class ClosureDialog extends StatelessWidget {
  Widget build() {
    Widget open() {
      return AlertDialog();
    }
    open();
    return Plain();
  }
}
class ShownDialog extends StatelessWidget {
  Widget build() => Plain();
  Widget show() => AlertDialog();
}
class WrongButton extends StatelessWidget {
  Widget build() => AlertDialog();
}
class RecursiveDialog extends StatelessWidget {
  Widget build() => _buildIt();
  Widget _buildIt() => Wrapper(child: _buildIt());
}
class SelfDialog extends StatelessWidget {
  Widget build() => SelfDialog();
}
class ReportDialog {
  Widget build() => AlertDialog();
}
'''),
        <String>{
          'AlertDialog',
          'PartDialog',
          'UnusedDialog',
          'ClosureDialog',
          'ShownDialog',
          'WrongButton',
          'RecursiveDialog',
          'SelfDialog',
          'ReportDialog',
        },
      );
    });

    test('[decision] need not take the suffix', () async {
      expect(
        await _collectReported('''
$widgets
class Lantern extends StatelessWidget {
  Widget build() => AlertDialog();
}
'''),
        <String>{'AlertDialog'},
      );
    });
  });

  test('[boundary] an indirect subclass takes the suffix of the nearest '
      'component', () async {
    expect(
      await _collectReported('''
abstract class FormField extends StatefulWidget {}
class LanternFormField extends FormField {}
class SmallLantern extends LanternFormField {}
class SmallLanternFormField extends LanternFormField {}
'''),
      <String>{'FormField', 'SmallLantern'},
    );
  });

  test(
    '[boundary] a suffix is whole words, and a State class ends in State',
    () async {
      expect(
        await _collectReported('''
class LanternContext {}
class LanternSemicolon {}
class Lantern extends StatefulWidget {}
class _LanternButtonState extends State<Lantern> {}
'''),
        isEmpty,
      );
    },
  );

  test('[decision] a name taken from a supertype is reported only at that '
      'supertype', () async {
    expect(
      await _collectReported('''
abstract class RouteBuilder {}
class LanternRouteBuilder extends RouteBuilder {}
class OtherRouteBuilder implements RouteBuilder {}
'''),
      <String>{'RouteBuilder'},
    );
  });

  test("[decision] a project's own plain class named like a component is not "
      'one, so its subclasses are not held to the suffix', () async {
    expect(
      await _collectReported('''
class Card {}
class Ace extends Card {}
'''),
      <String>{'Card'},
    );
  });

  test('[decision] no suffix ends in another, so a name has one owner', () {
    for (final MaterialComponent a in MaterialComponent.values) {
      expect(
        MaterialComponent.values.where(
          (MaterialComponent b) => b.matches(a.suffix),
        ),
        <MaterialComponent>[a],
      );
    }
  });

  test(
    'the message names the widget extended, or the suffix reserved',
    () async {
      final List<LintViolation> violations = await _run('''
$_framework
class SnackBar extends StatefulWidget {}
class Lantern extends SnackBar {}
''');
      expect(
        violations.map((LintViolation v) => v.message),
        <Matcher>[
          contains("'SnackBar', which is reserved"),
          contains('Lantern extends SnackBar'),
        ],
      );
    },
  );
}
