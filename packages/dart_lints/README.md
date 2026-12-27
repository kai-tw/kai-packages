# dart_lints

Custom Dart lint rules, configured per repository.

Every rule lives in this package. A project decides — in one YAML file — which
areas of its tree exist, which rules govern each, and what those rules should be
told about its conventions. Adding or removing a rule in a project is a line of
configuration, not a change here.

```bash
dart run dart_lints                    # every area declared in dart_lints.yaml
dart run dart_lints --area=test        # one area
dart run dart_lints lib --fix          # a path, applying auto-fixes
dart run dart_lints --skip-analyze     # custom rules only
```

## Configuration

`dart_lints.yaml`, at the repository root. Every glob resolves relative to that
file's directory.

```yaml
analyzer:
  command: dart            # dart | flutter | none
  args: [--fatal-infos]    # see "Why args is its own key" below
  paths: []                # empty = the areas' paths

exclude:
  - "**/*.freezed.dart"
  - "**/*.g.dart"

# Dart files that belong to no area. Anything else uncovered is an error.
coverageIgnore: []

bundles: [core, flutter, clean_arch, bloc, getit, log_system]
enable: []                 # individual rules outside the enabled bundles

areas:
  production:
    paths: ["lib/**"]
  test:
    paths: ["test/**", "integration_test/**"]
    disable: [avoid_record_types]
    # enable / options / analyzer may also be overridden per area

options:
  avoid_layer_violation:
    featureRoots: [lib/features, lib/modules]
    layers: [domain, data, presentation]
  avoid_high_cyclomatic_complexity:
    maxComplexity: 25      # error past this
    warnComplexity: 15     # warning past this

# A rule's most severe level: info, warning or error.
severity:
  function_verb_naming: error
```

### Severity

Every violation is an `error`, a `warning` or an `info`. **Only an error fails
the run**; warnings and infos are printed and counted in the summary. Under
GitHub Actions (`GITHUB_ACTIONS=true`) each one is also written as a workflow
command, so it shows on the pull request's diff.

Each rule has a default level: `error` for a rule that catches a defect, and
`warning` for one whose subject is a judgment call: a name, a shape, a
style. The naming rules below, `avoid_static_mapping`,
`avoid_static_only_class`, `avoid_static_only_extension`,
`avoid_multi_document_dartdoc`,
`prefer_positive_condition`, `avoid_while_true`, `avoid_hardcoded_color`,
`avoid_badge_wrapping_button`, `avoid_redundant_pop_callback`,
`prefer_named_subscription_callbacks`, `state_provides_copywith`,
`avoid_listenable_mock`, `avoid_catching_base_exception` and
`avoid_catching_abstract_exception` are warnings.
`avoid_high_cyclomatic_complexity` reports a warning past `warnComplexity` and
an error past `maxComplexity`.

`severity:` sets a rule's most severe level for the project, either way: a
rule set to `warning` reports no errors, and a rule set to `error` reports its
warnings as errors.

### Bundles

A bundle names **the framework family a rule's detection looks up** — not the
concern it enforces. That is what lets one rule set serve an application and a
pure-Dart library without either inheriting the other's assumptions.

| Bundle | Rules | Looks up |
|---|---|---|
| `core` | 31 (two opt-in) | nothing but Dart |
| `flutter` | 9 | Flutter / Material types |
| `clean_arch` | 12 (five opt-in) | a layered directory layout |
| `bloc` | 6 | `Cubit` / `Bloc` |
| `riverpod` | 1 | `Notifier` / `AsyncNotifier` / `StreamNotifier` |
| `getit` | 2 | a service locator |
| `log_system` | 2 | the `log_system` package |

A Riverpod project enables `riverpod` and neither `bloc` nor `getit`: those
rules resolve types it does not have, so they are dead weight rather than
silent gaps.

**A project's own rules** live in the project, not here: see *Rules a project
owns* below.

**Opt-in rules** sit in a bundle but are not switched on by it; only `enable:`
turns one on. A rule is opt-in when it needs a choice only the project can
make, which it declares as a required option — in the bundle's list it would
stop every project using the bundle until each made that choice.

### Naming rules

These enforce what a type's name claims: its family, its kind and its
category. A name is read as `<category words><kind word>`, split at case
changes, with an acronym kept as one word (`HTTPClientError` is `HTTP`,
`Client`, `Error`).

| Rule | Bundle | Checks |
|---|---|---|
| `sealed_family_naming` | `core` | a direct subtype of a `sealed` class starts with its category words and ends with its kind: `ConnectionFailure` → `ConnectionTimeoutFailure`. A kind of more than one word is listed in `kinds`: with `[ViewData]`, `LoanRowViewData` → `LoanRowHeaderViewData` |
| `failure_type_naming` | `core` | an `Error` subtype ends in `Error` and a class ending in `Error` is one; an `Exception` implementation ends in `failureWord` (`Exception`, the default, or `Failure`) and a class ending in it, or in `Exception`, is one. `exemptSubtypesOf` lists types whose subtypes are named by another scheme |
| `avoid_vague_type_words` | `core` | a type name must not *end* in `Manager`, `Helper`, `Util`, `Utils` — the last word has to name a kind, so `TaskManagerPage` is fine (`forbiddenWords` replaces the list); `scopedWords` forbids a word except on subtypes of listed types, e.g. `{word: Service, unlessExtends: [BackgroundService]}` |
| `bool_getter_naming` | `core` | a getter returning `bool` or `Future<bool>` (nullable or not) starts with `is`, `can`, `has` or `was`, and a getter named that way returns one; a method named that way with no parameters should be a getter: `bool isReady()` → `bool get isReady`. Methods with parameters, fields and `@override` members are left alone. `prefixes` replaces the list |
| `listener_naming` | `core` | a method or function this package declares, passed by name to `Stream.listen` (its `onData`, `onError:` or `onDone:`) or to any `add…Listener` / `remove…Listener`, is named `on` and a capital: `_onScroll`, not `_handleScroll`. Closures, parameters, fields and someone else's methods (`controller.add`) are left alone. `prefix` replaces `on` |
| `function_verb_naming` | `core` | a function or method name starts with a verb: `loadBooks`, not `books`. The verbs are a built-in list — Dart has no part of speech, and a dictionary would pass `book` and `file` as verbs — which `extraVerbs` adds to. Also passing: the `prefixes` `is`, `are`, `was`, `has`, `can`, `should`, `on`, `to`, `from`, `as`, `of` (replaceable); `maybe` before a passing name (`maybePop`); and a third-person verb (`contains`, `throwsA`) on a function returning `bool`, `Future<bool>` or `Matcher`. Getters, setters, operators, `@override`, a top-level `main` and anything carrying one of `exemptAnnotations` (say `[riverpod]`) are left alone. `setup`, `teardown`, `lookup` and `init` get `setUp`, `tearDown`, `lookUp` and `initialize` suggested |
| `interface_implementation_naming` | `core`, **opt-in** | an implementation of one of the package's own interfaces is named in the project's `style`, which is required: `impl` (`<Interface>Impl`; a second implementation adds its word before the interface's last word: `LoanRepository` → `LoanMemoryRepositoryImpl`), `tech_prefix` (`<Technology><Interface>`) or `impl_or_prefix` (either). A direct subtype of a `sealed` base is left to `sealed_family_naming`, which names it `<Category><Case><Kind>` |
| `avoid_reserved_widget_suffix` | `flutter` | a public widget does not end in `State`, `Cubit`, `Bloc`, `Notifier`, `Provider` or bare `Sheet`. A bare `Widget` is allowed; a project that forbids it lists it |
| `material_component_suffix` | `flutter` | a class that extends a Material 3 component ends in its suffix; a widget whose `build` returns one may; no other class, widget or not, ends in a reserved suffix. See the table below |
| `require_test_process_setup` | `flutter` | every `*_test.dart` under `test/` that imports `flutter_test` is covered by a `flutter_test_config.dart` whose `testExecutable` calls `prepareTestProcess()` from `package:test_toolkit`. Only the nearest config counts, as in `flutter test` itself |
| `require_cubit_suffix` | `bloc` | a `Cubit` / `Bloc` ends in `Cubit` / `Bloc`, a class with either suffix is one, and its state type is `<Concept>State` (`stateSuffix`) — asked only of the class that writes the state type argument and is not a test double, and satisfied by a `typedef` under the name it is written with. `stateHolders` configures the roles |
| `require_notifier_suffix` | `riverpod` | the same for `Notifier`, `AsyncNotifier` and `StreamNotifier`, without the state-type check. A code-generated notifier reaches a `$`-prefixed generated base instead of `Notifier`, so no role matches it and it is not checked at all — name included, whether it is written `Todos` or `TodosNotifier` |
| `domain_entity_suffix` | `clean_arch` | a public class in `<feature>/domain/entities/` ends in `Entity`; enums are not checked. `entityDirectory`, `suffix` and `forbiddenWords` (say `[Data]`) are the project's |

These are on by default in their bundles and report warnings (see
*Severity*), so upgrading shows what an existing codebase already has without
failing the run.

#### Suffixes `material_component_suffix` reserves

| Suffix | Components |
|---|---|
| `Scaffold` | `Scaffold` |
| `AppBar` | `AppBar`, `SliverAppBar`, `BottomAppBar` |
| `NavigationBar` | `NavigationBar`, `BottomNavigationBar` |
| `NavigationRail` | `NavigationRail` |
| `Drawer` | `Drawer`, `NavigationDrawer` |
| `TabBar` | `TabBar` |
| `Tab` | `Tab` |
| `SearchBar` | `SearchBar` |
| `MenuBar` | `MenuBar` |
| `Menu` | `DropdownMenu` |
| `Banner` | `MaterialBanner` |
| `SnackBar` | `SnackBar` |
| `Dialog` | `Dialog`, `AlertDialog`, `SimpleDialog`, `AboutDialog`, `DatePickerDialog`, `DateRangePickerDialog`, `TimePickerDialog` |
| `BottomSheet` | `BottomSheet` |
| `Tooltip` | `Tooltip` |
| `Badge` | `Badge` |
| `ProgressIndicator` | `ProgressIndicator`, `CircularProgressIndicator`, `LinearProgressIndicator`, `RefreshProgressIndicator` |
| `LoadingIndicator` | `LoadingIndicator` |
| `RefreshIndicator` | `RefreshIndicator` |
| `Card` | `Card` |
| `Tile` | `ListTile`, `AboutListTile`, `CheckboxListTile`, `RadioListTile`, `SwitchListTile`, `ExpansionTile`, `GridTile` |
| `Divider` | `Divider`, `VerticalDivider`, `PopupMenuDivider` |
| `CarouselView` | `CarouselView` |
| `Button` | `ButtonStyleButton`, `ElevatedButton`, `FilledButton`, `OutlinedButton`, `TextButton`, `IconButton`, `FloatingActionButton`, `SegmentedButton`, `BackButton`, `CloseButton`, `DrawerButton`, `EndDrawerButton`, `DropdownButton`, `PopupMenuButton`, `MenuItemButton`, `SubmenuButton`, `CheckboxMenuButton`, `RadioMenuButton`, `MaterialButton`, `RawMaterialButton` |
| `Chip` | `RawChip`, `Chip`, `ActionChip`, `ChoiceChip`, `FilterChip`, `InputChip` |
| `Checkbox` | `Checkbox` |
| `Radio` | `Radio` |
| `Switch` | `Switch` |
| `Slider` | `Slider`, `RangeSlider` |
| `TextField` | `TextField` |
| `FormField` | `FormField`, `TextFormField`, `DropdownButtonFormField`, `DropdownMenuFormField`, `InputDatePickerFormField` |
| `DatePicker` | `CalendarDatePicker` |
| `Text` | `Text`, `RichText`, `SelectableText` |
| `Icon` | `Icon`, `ImageIcon`, `AnimatedIcon` |
| `Builder` | `Builder`, `StatefulBuilder`, `LayoutBuilder`, `SliverLayoutBuilder`, `OrientationBuilder`, `FutureBuilder`, `StreamBuilderBase`, `StreamBuilder`, `ListenableBuilder`, `AnimatedBuilder`, `ValueListenableBuilder`, `TweenAnimationBuilder`, `DualTransitionBuilder` |

A `build` returns a component when it does so directly, or through a
conditional, a local variable, a helper method of the class, or the `child:` /
`builder:` of a wrapper such as `PopScope`. A component placed in `trailing:`
or `children:` does not count. `BottomSheet` is required of subclasses but not
reserved, because `showModalBottomSheet` wraps any widget and
`avoid_reserved_widget_suffix` asks for that name. A class whose supertype
already ends in the suffix is not reported; the supertype is, if it is yours.

⚠️ `avoid_shared_preferences_outside_owner` reports **every**
`shared_preferences` import until its `ownerPaths` is set, so a repository
enabling `clean_arch` configures that option or disables the rule in an area.
The silent alternative — unconfigured means allow everything — would let the
rule pass while inert.

### Architecture rules

Six opt-in rules hold a project to one layout. They know no folder names: the
project lists its own.

| Rule | Bundle | Checks |
|---|---|---|
| `restrict_file_location` | `clean_arch` | a file matches one of the `allowed` path patterns and none of `denied` |
| `restrict_import_targets` | `clean_arch` | an import or export of a project file, conditional ones included, is listed in the importing file's boundary. The first entry of `boundaries` whose `from` matches decides; a file no entry matches is not checked. `<capsule>` in `to` is the importing file's own folder among `capsules` (default `[lib/features/*]`) |
| `require_folder_suffix` | `clean_arch` | a public class in a folder of `folders` ends in one of its `suffixes`, and a class ending in one of them sits in such a folder. Enums are not checked |
| `require_feature_prefix` | `clean_arch` | a public type under `lib/features/gift_card/` starts with `GiftCard`. `featureRoots` replaces `[lib/features]`. There is no option for a shorter name |
| `require_mirrored_test` | `clean_arch` | `test/a/b_test.dart`, or `test/a/b_<more words>_test.dart`, has a `lib/a/b.dart`. Any other file under `test/` sits in `helperFolders` (default `[test/helpers]`) |
| `require_enum_suffix` | `core` | a public enum ends in `suffix` (default `Enum`) |

Path patterns are globs from the project root: `*` stays in one folder level,
`**` crosses levels, `{a,b}` is either.

```yaml
enable: [restrict_file_location, restrict_import_targets, require_folder_suffix]

options:
  restrict_file_location:
    allowed:
      - lib/main.dart
      - lib/features/*/data/repositories/*.dart
      - lib/features/*/domain/{entities,repositories}/*.dart
      - lib/features/*/presentation/*/*.dart
  restrict_import_targets:
    boundaries:
      - from: lib/features/*/domain/**
        to: ["<capsule>/domain/**"]
      - from: lib/features/*/{data,presentation}/**
        to: ["<capsule>/**", "lib/core/**"]
  require_folder_suffix:
    folders:
      - paths: lib/features/*/domain/repositories/*.dart
        suffixes: Repository
      - paths: lib/features/*/data/repositories/*.dart
        suffixes: RepositoryImpl

severity:                  # while an existing codebase moves over
  restrict_file_location: info
  restrict_import_targets: info
  require_folder_suffix: info
```

### Rules a project owns

A rule that only one application can possibly want belongs in that
application, not here. Dart links what it compiles, so such a rule cannot be
loaded into this package's binary at run time — the project runs **its own
entry point** instead, and hands its rules in:

```dart
// tool/lint.dart, in the project
import 'package:dart_lints/dart_lints.dart';

import 'lint_rules/analytics_param_namespace.dart';

Future<void> main(List<String> args) => DartLintsCli(
  name: 'tool/lint.dart',
  extraRules: <RuleDescriptor>[
    RuleDescriptor(
      name: 'analytics_param_namespace',
      bundle: 'app',
      create: (Map<String, Object?> options) => AnalyticsParamNamespace(),
    ),
  ],
).run(args);
```

```yaml
bundles: [core, flutter, app]   # `app` is the project's own
```

Run it as `dart run tool/lint.dart`, with the same arguments and the same
`dart_lints.yaml`. From there a project rule is a rule like any other: enabled
by bundle or by name, its options declared and validated, its name checked for
typos, `--fix` applied if it offers one. Implement `LintRule`,
`ResolvedLintRule` or `ProjectLintRule` — the same three this package's own
rules implement.

A project rule may not take the name of a built-in one: two rules answering to
one name would make the config say one thing and mean another, so it throws.

### Validation fails closed

A configuration fault stops the run with exit 2 before anything is analyzed.
There is no warning level, because a mistyped rule name that merely warned would
leave the rule disabled while the run still reported success — the one failure a
linter cannot detect about itself.

Checked: every rule, bundle and area name against the registry; every option key
against the rule that accepts it; every option value against the type that key
declares; and **every Dart file against the areas** — a file that no area claims
and `coverageIgnore` does not list is an error, not a silent skip.

That last check is per **file**, not per directory. A directory-level check
passes on `packages/*/lib/**` while `packages/x/bin/main.dart` matches nothing
and goes unlinted, which is exactly the shape that escapes notice.

Files git ignores are not scanned. In-repo worktrees are common enough that the
naive walk finds thousands of checked-out copies no area could sensibly claim —
on one repository, 5535 Dart files versus 2217 real ones.

### Why `args` is its own key

Linter diagnostics are INFO severity. Without `--fatal-infos`, `dart analyze`
prints every lint and still exits 0 — the rules become decoration. Keeping the
flags separate from the command is what stops that guarantee disappearing when a
project's analyzer step is edited.

`paths` is separate for the mirror-image reason: a project may want its custom
rules over a directory whose stock-analyzer errors it has not triaged yet, and
collapsing the two keys would force it to choose.

Left empty, the stock analyzer receives **the areas' own roots** — not the
repository root. That distinction is not cosmetic: a Flutter project's `build/`
holds hundreds of generated files that no `analysis_options.yaml` excludes by
default, and pointing the analyzer at the root reports every one of them.
Measured on one project, 912 of its 995 findings came from `build/` and 5 from
`lib/`. Set `paths` explicitly only to *narrow* further.

## The analyzer version pin

`analyzer: ">=10.0.0 <11.0.0"`. **Three independent constraints hold it there.**
Lifting one does not lift the pin:

1. **This package.** analyzer 12.0.0 removed `ClassDeclaration.name` and
   `.members`, which several rules use directly.
2. **A consuming app's codegen stack.** `build`, `freezed`, `json_serializable`,
   `source_gen` and `build_runner` all declare `analyzer <11.0.0`.
3. **`dart_style` 3.1.7** declares `analyzer >=10.0.0 <12.0.0`.

The rules that use the removed APIs have tests, so lifting the pin fails loudly
rather than silently changing behaviour.

One consequence worth knowing: a pinned older analyzer cannot parse syntax added
later. Rather than skip such a file quietly, the runner lists every file it could
not resolve and exits non-zero — an unlinted file otherwise reports no violations
and reads exactly like a clean one.

## Developing a rule

Local iteration does not need a tag:

```yaml
dev_dependencies:
  dart_lints:
    git: { url: …/kai-packages.git, path: packages/dart_lints, ref: dart_lints-v0.1.0 }

dependency_overrides:
  dart_lints: { path: ../kai-packages/packages/dart_lints }
```

Verified working: pub accepts a path override onto a workspace member from
outside that workspace. Drop the override and bump `ref` when the change lands.

Run `dart format` after `--fix`; save your open files first, since fixes are
written from the buffer the offsets were computed against.

## Adopting it

**Order matters when a repository already has a lint package.** Coverage
validation is fail-closed and per file, so an old `packages/<x>_lints/` still on
disk is dozens of Dart files that the new configuration does not claim — placing
`dart_lints.yaml` before deleting the old package fails immediately. Delete
first, or give the old tree a transitional area.

**Expect the violation count to rise, and read it carefully.** Rules whose scope
was hardcoded now take it from configuration, which usually means they cover
more than before. On one repository `avoid_hardcoded_color` went from 14 to 25 —
and 25 was exactly the number its own design documentation had recorded as
outstanding debt. Those 11 were never examined by the rule; they are not a
regression the migration introduced. Separate the two before triaging:

- **New coverage** — code this rule never looked at. Real findings.
- **Behaviour change** — the same code judged differently. Rare, and worth
  understanding before fixing.

**Some exemptions are the configuration's job, not the rule's.** Rules no longer
carry their own "is this a test file?" predicates: a second definition of that,
living beside the one a project already declares as an area, is free to drift
with nothing to catch the disagreement. Disable a rule in the area where it does
not apply.

Prefer disabling for a reason you can state. An exemption that exists because a
tool cannot express something is a different kind of debt from one that exists
because you decided — and only the second stays true a year later.
