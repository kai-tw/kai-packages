import '../core/name_words.dart';

/// One suffix reserved for a Material 3 component, and the Flutter widgets
/// that are that component.
class MaterialComponent {
  const MaterialComponent({
    required this.suffix,
    required this.types,
    this.isExclusive = true,
  });

  /// What the name of a class extending one of [types] ends in.
  final String suffix;

  /// The Flutter widgets that are this component. A widget that extends
  /// another listed one still has its own entry, so the table reads as the
  /// full list.
  final Set<String> types;

  /// Whether a class that is not this component may not end in [suffix].
  final bool isExclusive;

  /// Compared word by word: `Context` does not end in the word `Text`.
  bool matches(String name) {
    final List<String> words = NameWords(name).words;
    final List<String> suffixWords = NameWords(suffix).words;
    final int start = words.length - suffixWords.length;
    return start >= 0 && words.sublist(start).join() == suffix;
  }

  /// The common Material 3 components, plus the `widgets` library's `Text`,
  /// `Icon`, `FormField` and builders that Material screens are made of.
  ///
  /// No suffix here ends in another one, so a name matches at most one entry.
  static const List<MaterialComponent> values = <MaterialComponent>[
    // Structure and navigation.
    MaterialComponent(suffix: 'Scaffold', types: <String>{'Scaffold'}),
    MaterialComponent(
      suffix: 'AppBar',
      types: <String>{'AppBar', 'SliverAppBar', 'BottomAppBar'},
    ),
    MaterialComponent(
      suffix: 'NavigationBar',
      types: <String>{'NavigationBar', 'BottomNavigationBar'},
    ),
    MaterialComponent(
      suffix: 'NavigationRail',
      types: <String>{'NavigationRail'},
    ),
    MaterialComponent(
      suffix: 'Drawer',
      types: <String>{'Drawer', 'NavigationDrawer'},
    ),
    MaterialComponent(suffix: 'TabBar', types: <String>{'TabBar'}),
    MaterialComponent(suffix: 'Tab', types: <String>{'Tab'}),
    MaterialComponent(suffix: 'SearchBar', types: <String>{'SearchBar'}),
    MaterialComponent(suffix: 'MenuBar', types: <String>{'MenuBar'}),
    MaterialComponent(suffix: 'Menu', types: <String>{'DropdownMenu'}),
    // Messages and surfaces.
    MaterialComponent(suffix: 'Banner', types: <String>{'MaterialBanner'}),
    MaterialComponent(suffix: 'SnackBar', types: <String>{'SnackBar'}),
    MaterialComponent(
      suffix: 'Dialog',
      types: <String>{
        'Dialog',
        'AlertDialog',
        'SimpleDialog',
        'AboutDialog',
        'DatePickerDialog',
        'DateRangePickerDialog',
        'TimePickerDialog',
      },
    ),
    // Not exclusive: `showModalBottomSheet` wraps any widget in a BottomSheet,
    // and `avoid_reserved_widget_suffix` tells that widget to end in
    // `BottomSheet`.
    MaterialComponent(
      suffix: 'BottomSheet',
      types: <String>{'BottomSheet'},
      isExclusive: false,
    ),
    MaterialComponent(suffix: 'Tooltip', types: <String>{'Tooltip'}),
    MaterialComponent(suffix: 'Badge', types: <String>{'Badge'}),
    MaterialComponent(
      suffix: 'ProgressIndicator',
      types: <String>{
        'ProgressIndicator',
        'CircularProgressIndicator',
        'LinearProgressIndicator',
        'RefreshProgressIndicator',
      },
    ),
    MaterialComponent(
      suffix: 'LoadingIndicator',
      types: <String>{'LoadingIndicator'},
    ),
    MaterialComponent(
      suffix: 'RefreshIndicator',
      types: <String>{'RefreshIndicator'},
    ),
    // Containment.
    MaterialComponent(suffix: 'Card', types: <String>{'Card'}),
    MaterialComponent(
      suffix: 'Tile',
      types: <String>{
        'ListTile',
        'AboutListTile',
        'CheckboxListTile',
        'RadioListTile',
        'SwitchListTile',
        'ExpansionTile',
        'GridTile',
      },
    ),
    MaterialComponent(
      suffix: 'Divider',
      types: <String>{'Divider', 'VerticalDivider', 'PopupMenuDivider'},
    ),
    MaterialComponent(suffix: 'CarouselView', types: <String>{'CarouselView'}),
    // Actions.
    MaterialComponent(
      suffix: 'Button',
      types: <String>{
        'ButtonStyleButton',
        'ElevatedButton',
        'FilledButton',
        'OutlinedButton',
        'TextButton',
        'IconButton',
        'FloatingActionButton',
        'SegmentedButton',
        'BackButton',
        'CloseButton',
        'DrawerButton',
        'EndDrawerButton',
        'DropdownButton',
        'PopupMenuButton',
        'MenuItemButton',
        'SubmenuButton',
        'CheckboxMenuButton',
        'RadioMenuButton',
        'MaterialButton',
        'RawMaterialButton',
      },
    ),
    MaterialComponent(
      suffix: 'Chip',
      types: <String>{
        'RawChip',
        'Chip',
        'ActionChip',
        'ChoiceChip',
        'FilterChip',
        'InputChip',
      },
    ),
    // Input.
    MaterialComponent(suffix: 'Checkbox', types: <String>{'Checkbox'}),
    MaterialComponent(suffix: 'Radio', types: <String>{'Radio'}),
    MaterialComponent(suffix: 'Switch', types: <String>{'Switch'}),
    MaterialComponent(
      suffix: 'Slider',
      types: <String>{'Slider', 'RangeSlider'},
    ),
    MaterialComponent(suffix: 'TextField', types: <String>{'TextField'}),
    MaterialComponent(
      suffix: 'FormField',
      types: <String>{
        'FormField',
        'TextFormField',
        'DropdownButtonFormField',
        'DropdownMenuFormField',
        'InputDatePickerFormField',
      },
    ),
    MaterialComponent(
      suffix: 'DatePicker',
      types: <String>{'CalendarDatePicker'},
    ),
    // Content and builders, from the `widgets` library.
    MaterialComponent(
      suffix: 'Text',
      types: <String>{'Text', 'RichText', 'SelectableText'},
    ),
    MaterialComponent(
      suffix: 'Icon',
      types: <String>{'Icon', 'ImageIcon', 'AnimatedIcon'},
    ),
    MaterialComponent(
      suffix: 'Builder',
      types: <String>{
        'Builder',
        'StatefulBuilder',
        'LayoutBuilder',
        'SliverLayoutBuilder',
        'OrientationBuilder',
        'FutureBuilder',
        'StreamBuilderBase',
        'StreamBuilder',
        'ListenableBuilder',
        'AnimatedBuilder',
        'ValueListenableBuilder',
        'TweenAnimationBuilder',
        'DualTransitionBuilder',
      },
    ),
  ];
}
