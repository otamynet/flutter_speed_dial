import 'package:flutter/material.dart';
import 'package:flutter_speed_dial/flutter_speed_dial.dart';
import 'package:flutter_test/flutter_test.dart';

/// Lifecycle tests around the overlay-entry teardown reworked in this fork.
///
/// Motivating crash: "Null check operator used on a null value" at
/// `package:flutter/src/widgets/overlay.dart` -> `OverlayEntry.remove`, with
/// `_SpeedDialState.dispose` directly beneath it in the stack. The close
/// animation's completion callback and [State.dispose] both removed the
/// overlay entries. `dispose` guarded on [OverlayEntry.mounted], which reports
/// whether the entry's *widget* is built — not whether the entry is still
/// inserted in an [Overlay]. `remove()` clears the overlay reference but
/// leaves the widget mounted until the overlay rebuilds, so inside that window
/// the guard passed and the second `remove()` dereferenced a null overlay. The
/// framework's `assert(_overlay != null)` is stripped in release, so production
/// crashed instead of asserting.
///
/// HONEST SCOPE: these are NOT regression tests for that crash. They were
/// checked against the unpatched upstream code and all five still pass there,
/// so they do not reproduce the failure. The crash needs [State.dispose] to run
/// after `remove()` but before the overlay's own rebuild unmounts the entry
/// widget, and `WidgetTester` gives no way to land inside that sub-frame window
/// deterministically. What these DO cover is that every teardown ordering
/// reachable from the public API — dispose while open, mid-close, after close,
/// with and without `renderOverlay`, and across repeated cycles — completes
/// without throwing and without tripping the framework's dispose asserts. Treat
/// them as a guard against this fork's rework regressing, not as proof the
/// original bug is fixed. That proof is the code reading in
/// `_removeAndDisposeOverlays`.
///
/// The dial is driven through [SpeedDial.openCloseDial] rather than by tapping
/// the FAB: once the dial is open the background overlay absorbs pointer
/// events, so `tester.tap` never reaches the button and the close path would
/// silently never run — an earlier version of these tests passed for exactly
/// that reason, having never closed the dial at all.
void main() {
  const Duration kAnim = Duration(milliseconds: 150);

  Widget wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

  SpeedDial buildDial(
    ValueNotifier<bool> openClose, {
    bool renderOverlay = true,
  }) =>
      SpeedDial(
        icon: Icons.add,
        renderOverlay: renderOverlay,
        openCloseDial: openClose,
        animationDuration: kAnim,
        children: <SpeedDialChild>[
          SpeedDialChild(child: const Icon(Icons.edit), label: 'Edit'),
          SpeedDialChild(child: const Icon(Icons.share), label: 'Share'),
        ],
      );

  testWidgets(
    'disposing in the window between close and the overlay rebuild does not throw',
    (WidgetTester tester) async {
      final ValueNotifier<bool> openClose = ValueNotifier<bool>(false);
      addTearDown(openClose.dispose);

      await tester.pumpWidget(wrap(buildDial(openClose)));
      openClose.value = true;
      await tester.pumpAndSettle();

      // Start closing, then land exactly on the frame where the reverse
      // animation completes and its whenComplete callback removes the entries.
      openClose.value = false;
      await tester.pump();
      await tester.pump(kAnim);

      // Tear the dial down before the overlay has rebuilt and unmounted the
      // entry widgets. This is the exact window the crash lived in.
      await tester.pumpWidget(wrap(const SizedBox.shrink()));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'disposing mid-close, before the animation completes, does not throw',
    (WidgetTester tester) async {
      final ValueNotifier<bool> openClose = ValueNotifier<bool>(false);
      addTearDown(openClose.dispose);

      await tester.pumpWidget(wrap(buildDial(openClose)));
      openClose.value = true;
      await tester.pumpAndSettle();

      openClose.value = false;
      await tester.pump();
      // Part-way through the reverse: dispose wins the race, and the completion
      // callback must then find nothing left to remove.
      await tester.pump(const Duration(milliseconds: 40));

      await tester.pumpWidget(wrap(const SizedBox.shrink()));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('disposing while the dial is open does not throw', (
    WidgetTester tester,
  ) async {
    final ValueNotifier<bool> openClose = ValueNotifier<bool>(false);
    addTearDown(openClose.dispose);

    await tester.pumpWidget(wrap(buildDial(openClose)));
    openClose.value = true;
    await tester.pumpAndSettle();

    await tester.pumpWidget(wrap(const SizedBox.shrink()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('renderOverlay: false — only the children entry is tracked', (
    WidgetTester tester,
  ) async {
    final ValueNotifier<bool> openClose = ValueNotifier<bool>(false);
    addTearDown(openClose.dispose);

    await tester.pumpWidget(wrap(buildDial(openClose, renderOverlay: false)));
    openClose.value = true;
    await tester.pumpAndSettle();

    openClose.value = false;
    await tester.pump();
    await tester.pump(kAnim);

    await tester.pumpWidget(wrap(const SizedBox.shrink()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('repeated open/close cycles survive a final teardown', (
    WidgetTester tester,
  ) async {
    final ValueNotifier<bool> openClose = ValueNotifier<bool>(false);
    addTearDown(openClose.dispose);

    await tester.pumpWidget(wrap(buildDial(openClose)));

    for (int i = 0; i < 3; i++) {
      openClose.value = true;
      await tester.pumpAndSettle();
      openClose.value = false;
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(wrap(const SizedBox.shrink()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
