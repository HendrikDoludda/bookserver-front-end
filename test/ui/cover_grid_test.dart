import 'dart:async';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/contrast.dart';
import '../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  final cards = find.byType(CoverCard);

  /// Shows [count] cards named by [nameOf], with the detail [detailOf] gives if any, in a grid
  /// [width] wide, its text at [textScale] times the normal size, scrolled by [controller]; answers
  /// the indexes of the cards tapped, in order.
  Future<List<int>> showGrid(
    WidgetTester tester, {
    required double width,
    int count = 6,
    String Function(int index)? nameOf,
    String Function(int index)? detailOf,
    double textScale = 1,
    CoverGridController? controller,
  }) async {
    final taps = <int>[];
    await pumpScreen(
      tester,
      catalog: english,
      screen: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: CoverGrid(
                  controller: controller,
                  itemCount: count,
                  withDetail: detailOf != null,
                  itemBuilder: (context, index) => CoverCard(
                    cover: const AspectRatio(
                      aspectRatio: Covers.aspectRatio,
                      child: Placeholder(),
                    ),
                    name: nameOf?.call(index) ?? 'card $index',
                    detail: detailOf?.call(index),
                    onTap: () => taps.add(index),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return taps;
  }

  testWidgets(
    'fits as many columns as the width takes, none wider than a card gets',
    (tester) async {
      // Width, columns: the grid keeps a gap of Spacing.medium around and between cards.
      for (final (width, columns) in [(800.0, 4), (400.0, 2), (150.0, 1)]) {
        await showGrid(tester, width: width);

        final firstRow = cards.evaluate().where(
          (card) =>
              tester.getTopLeft(find.byWidget(card.widget)).dy ==
              tester.getTopLeft(cards.first).dy,
        );
        final cardWidth = tester.getSize(cards.first).width;
        expect(firstRow, hasLength(columns), reason: 'at $width');
        expect(cardWidth, lessThanOrEqualTo(Covers.maxTileWidth));
        expect(
          columns * cardWidth + (columns + 1) * Spacing.medium,
          moreOrLessEquals(width),
          reason: 'the cards fill the width at $width',
        );
      }
    },
  );

  testWidgets(
    'a long name at twice the text size gets two whole lines under its cover',
    (tester) async {
      const long =
          'a name far too long for two lines under a cover this narrow';
      await showGrid(
        tester,
        width: 400,
        count: 2,
        nameOf: (_) => long,
        textScale: 2,
      );

      expect(tester.takeException(), isNull);
      final name = tester.renderObject<RenderParagraph>(find.text(long).first);
      expect(name.didExceedMaxLines, isTrue, reason: 'cut after two lines');
      expect(
        name.textSize.height,
        lessThanOrEqualTo(name.size.height),
        reason: 'both lines fit the room the card leaves for its name',
      );
      final cover = tester.getSize(find.byType(Placeholder).first);
      expect(cover.height, moreOrLessEquals(cover.width / Covers.aspectRatio));
    },
  );

  testWidgets('a detail sits right under the name, in one more line of card', (
    tester,
  ) async {
    await showGrid(tester, width: 400, count: 2);
    final plainHeight = tester.getSize(cards.first).height;

    await showGrid(tester, width: 400, count: 2, detailOf: (i) => '$i series');

    final name = find.text('card 0');
    final detail = find.text('0 series');
    expect(
      tester.getTopLeft(detail),
      tester.getBottomLeft(name),
      reason: 'under a one-line name, not at the bottom of the card',
    );
    expect(
      tester.getSize(cards.first).height - plainHeight,
      moreOrLessEquals(tester.getSize(detail).height),
    );
  });

  testWidgets('a long name and its detail fit the narrowest card and the widest, at the normal text size and '
      'twice it', (tester) async {
    const long = 'a name far too long for two lines under a cover this narrow';
    // Grid width, card width: the narrowest two columns, then two of the widest cards.
    for (final (width, cardWidth) in [(213.0, 82.5), (408.0, 180.0)]) {
      for (final textScale in [1.0, 2.0]) {
        final at = 'at $width, text × $textScale';
        await showGrid(
          tester,
          width: width,
          count: 2,
          nameOf: (_) => long,
          detailOf: (_) => '12 series',
          textScale: textScale,
        );

        expect(tester.takeException(), isNull, reason: at);
        expect(tester.getSize(cards.first).width, moreOrLessEquals(cardWidth));
        final name = tester.renderObject<RenderParagraph>(
          find.text(long).first,
        );
        expect(name.didExceedMaxLines, isTrue, reason: 'cut, $at');
        expect(
          name.textSize.height,
          lessThanOrEqualTo(name.size.height),
          reason: at,
        );
        final detail = find.text('12 series').first;
        expect(
          tester.getBottomLeft(detail).dy,
          lessThanOrEqualTo(
            tester.getBottomLeft(cards.first).dy - Borders.card,
          ),
          reason: 'the detail stays inside its card\'s border, $at',
        );
      }
    }
  });

  testWidgets('a card with a detail is one button, named by both', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await showGrid(tester, width: 400, count: 1, detailOf: (_) => '3 series');

    expect(
      tester.getSemantics(cards),
      isSemantics(
        label: 'card 0\n3 series',
        isButton: true,
        hasTapAction: true,
      ),
    );
    semantics.dispose();
  });

  testWidgets('a card is one button, named by its name', (tester) async {
    final semantics = tester.ensureSemantics();
    await showGrid(tester, width: 400, count: 1);

    expect(
      tester.getSemantics(cards),
      isSemantics(label: 'card 0', isButton: true, hasTapAction: true),
    );
    semantics.dispose();
  });

  testWidgets(
    'a card that is nothing to tap reads as its name, not as a button',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpScreen(
        tester,
        catalog: english,
        screen: Scaffold(
          body: CoverGrid(
            itemCount: 1,
            withDetail: true,
            itemBuilder: (context, index) => const CoverCard(
              cover: AspectRatio(
                aspectRatio: Covers.aspectRatio,
                child: Placeholder(),
              ),
              name: 'Amy Adams',
              detail: 'Louise Banks',
              onTap: null,
              button: false,
            ),
          ),
        ),
      );

      expect(
        tester.getSemantics(cards),
        isSemantics(
          label: 'Amy Adams\nLouise Banks',
          isButton: false,
          hasTapAction: false,
        ),
      );
      semantics.dispose();
    },
  );

  testWidgets('a tap on the cover or on the name opens the card', (
    tester,
  ) async {
    final taps = await showGrid(tester, width: 400, count: 2);

    await tester.tapAt(tester.getCenter(find.byType(Placeholder).at(1)));
    await tester.tapAt(tester.getCenter(find.text('card 0')));

    expect(taps, [1, 0]);
  });

  testWidgets('a card without a tap is a button that says it is disabled', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpScreen(
      tester,
      catalog: english,
      screen: const Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 120,
            height: 240,
            child: CoverCard(
              cover: AspectRatio(
                aspectRatio: Covers.aspectRatio,
                child: Placeholder(),
              ),
              name: 'card 0',
              onTap: null,
            ),
          ),
        ),
      ),
    );

    expect(
      tester.getSemantics(cards),
      isSemantics(
        label: 'card 0',
        isButton: true,
        hasEnabledState: true,
        isEnabled: false,
        hasTapAction: false,
      ),
    );
    semantics.dispose();
  });

  /// Shows one card in a grid 400 wide, read as far as [progress] or [finished], whose tap calls
  /// [onTap] and long press [onLongPress], with [action] on its cover, in [theme] if given.
  Future<void> showCard(
    WidgetTester tester, {
    double? progress,
    bool finished = false,
    VoidCallback? onTap,
    VoidCallback? onLongPress,
    ThemeData? theme,
    Widget? badge,
    CardAction? action,
  }) => pumpScreen(
    tester,
    catalog: english,
    theme: theme,
    screen: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 400,
          child: CoverGrid(
            itemCount: 1,
            itemBuilder: (context, index) => CoverCard(
              cover: const AspectRatio(
                aspectRatio: Covers.aspectRatio,
                child: Placeholder(),
              ),
              name: 'card 0',
              onTap: onTap ?? () {},
              progress: progress,
              finished: finished,
              onLongPress: onLongPress,
              badge: badge,
              action: action,
            ),
          ),
        ),
      ),
    ),
  );

  final bar = find.byType(LinearProgressIndicator);
  final check = find.byIcon(Icons.check);

  testWidgets('a card is gray and bordered in the highlight, its bar in the highlight and its check black on '
      'a highlight circle, in both themes', (tester) async {
    for (final theme in [lightTheme, darkTheme]) {
      final colors = theme.colorScheme;
      final mode = theme.brightness.name;

      await showCard(tester, progress: 0.4, theme: theme);
      // A theme that replaces another fades in, as MaterialApp animates the change.
      await tester.pumpAndSettle();

      final card = tester.widget<Material>(
        find.descendant(of: cards, matching: find.byType(Material)).first,
      );
      expect(card.color, colors.surfaceContainer, reason: mode);
      final shape = card.shape! as RoundedRectangleBorder;
      expect(shape.side.color, colors.highlight, reason: mode);
      expect(shape.side.width, Borders.card);
      expect(shape.borderRadius, BorderRadius.circular(Radii.card));
      final indicator = tester.widget<LinearProgressIndicator>(bar);
      expect(indicator.color, colors.highlight, reason: mode);
      expect(
        contrast(indicator.color!, indicator.backgroundColor!),
        greaterThanOrEqualTo(3),
        reason: 'the bar against its track, $mode',
      );

      await showCard(tester, finished: true, theme: theme);

      final circle = tester.widget<Container>(
        find.ancestor(of: check, matching: find.byType(Container)).first,
      );
      expect(
        (circle.decoration! as BoxDecoration).color,
        colors.highlight,
        reason: mode,
      );
      expect(tester.widget<Icon>(check).color, colors.onHighlight);
      expect(
        tester.getSize(find.byWidget(circle)),
        const Size.square(Covers.checkCircle),
      );
    }
  });

  testWidgets('how far a card was read is a bar along its cover\'s bottom', (
    tester,
  ) async {
    await showCard(tester);
    final plainHeight = tester.getSize(cards).height;
    expect(bar, findsNothing);
    expect(check, findsNothing);

    await showCard(tester, progress: 0.4);

    expect(tester.widget<LinearProgressIndicator>(bar).value, 0.4);
    final cover = find.byType(Placeholder);
    expect(tester.getBottomLeft(bar), tester.getBottomLeft(cover));
    expect(tester.getSize(bar).width, tester.getSize(cover).width);
    expect(check, findsNothing);
    expect(
      tester.getSize(cards).height,
      plainHeight,
      reason: 'the card keeps its height',
    );
  });

  testWidgets('a finished card shows a check in place of its bar', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();

    await showCard(tester, progress: 0.4, finished: true);

    expect(bar, findsNothing);
    expect(check, findsOneWidget);
    final cover = find.byType(Placeholder);
    expect(
      tester.getRect(cover).contains(tester.getCenter(check)),
      isTrue,
      reason: 'on the cover',
    );
    expect(
      tester.getSemantics(cards),
      isSemantics(
        label: '${english.text('browse.finished')}\ncard 0',
        isButton: true,
        hasTapAction: true,
      ),
    );
    semantics.dispose();
  });

  testWidgets('a badge sits on the cover\'s top left, across from the finished check, and is read '
      'before it', (tester) async {
    final semantics = tester.ensureSemantics();
    const badgeKey = Key('badge');

    await showCard(
      tester,
      finished: true,
      badge: Semantics(
        label: 'badge',
        child: const SizedBox.square(
          key: badgeKey,
          dimension: Covers.checkCircle,
        ),
      ),
    );

    final cover = tester.getRect(find.byType(Placeholder));
    expect(
      tester.getTopLeft(find.byKey(badgeKey)),
      cover.topLeft + const Offset(Spacing.small, Spacing.small),
    );
    expect(
      tester.getTopRight(check).dx,
      lessThanOrEqualTo(cover.right - Spacing.small),
    );
    expect(
      tester.getRect(find.byKey(badgeKey)).overlaps(tester.getRect(check)),
      isFalse,
    );
    expect(
      tester.getSemantics(cards),
      isSemantics(
        label: 'badge\n${english.text('browse.finished')}\ncard 0',
        isButton: true,
        hasTapAction: true,
      ),
    );
    semantics.dispose();
  });

  group('an action', () {
    final button = find.byType(IconButton);
    double opacity(WidgetTester tester) => tester
        .widget<AnimatedOpacity>(
          find.ancestor(of: button, matching: find.byType(AnimatedOpacity)),
        )
        .opacity;

    /// An action that counts its presses, each done once [done] completes.
    ({CardAction action, List<Completer<void>> presses}) counted() {
      final presses = <Completer<void>>[];
      return (
        action: CardAction(
          icon: Icons.play_arrow,
          label: 'Continue',
          onPressed: () {
            presses.add(Completer<void>());
            return presses.last.future;
          },
        ),
        presses: presses,
      );
    }

    testWidgets('sits on the cover\'s bottom right, above its bar, a button of its own beside the '
        'card', (tester) async {
      final semantics = tester.ensureSemantics();
      await showCard(tester, progress: 0.5, action: counted().action);

      final cover = tester.getRect(find.byType(Placeholder));
      expect(
        tester.getBottomRight(button),
        cover.bottomRight - const Offset(Spacing.small, Spacing.small),
      );
      expect(tester.getRect(button).overlaps(tester.getRect(bar)), isFalse);
      expect(
        tester.getSemantics(find.text('card 0')),
        isSemantics(label: 'card 0', isButton: true, hasTapAction: true),
      );
      expect(
        tester.getSemantics(button),
        isSemantics(
          tooltip: 'Continue',
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          hasTapAction: true,
        ),
      );
      semantics.dispose();
    });

    testWidgets('a press runs it, never the card, and shows a spinner that takes no press until '
        'it is done', (tester) async {
      var cardTaps = 0;
      final (:action, :presses) = counted();
      await showCard(tester, onTap: () => cardTaps++, action: action);

      await tester.tap(button);
      await tester.pump();
      expect((presses.length, cardTaps), (1, 0));
      expect(find.byIcon(Icons.play_arrow), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await tester.tap(button);
      await tester.pump();
      expect(presses, hasLength(1));

      presses.single.complete();
      await tester.pump();
      expect(find.byIcon(Icons.play_arrow), findsOneWidget);
      await tester.tap(button);
      expect((presses.length, cardTaps), (2, 0));
    });

    testWidgets('without a mouse it always shows; with one only while the card is hovered or '
        'focused, and keys reach it', (tester) async {
      final semantics = tester.ensureSemantics();
      final (:action, :presses) = counted();
      await showCard(tester, action: action);
      expect(opacity(tester), 1);

      const outside = Offset(700, 500);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: outside);
      await tester.pumpAndSettle();
      expect(opacity(tester), 0);
      expect(
        tester.getSemantics(button),
        isSemantics(tooltip: 'Continue', isButton: true, hasTapAction: true),
        reason: 'hidden from sight only',
      );

      await mouse.moveTo(tester.getCenter(find.byType(Placeholder)));
      await tester.pumpAndSettle();
      expect(opacity(tester), 1);
      await mouse.moveTo(tester.getCenter(button));
      await tester.pumpAndSettle();
      expect(opacity(tester), 1, reason: 'over the action itself');
      await mouse.moveTo(outside);
      await tester.pumpAndSettle();
      expect(opacity(tester), 0);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(opacity(tester), 1, reason: 'the card focused');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(opacity(tester), 1, reason: 'the action focused');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(presses, hasLength(1));
      presses.single.complete();

      await mouse.removePointer();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(opacity(tester), 1, reason: 'the mouse gone, focus elsewhere');
      semantics.dispose();
    });

    testWidgets('a card without one has no button on its cover', (
      tester,
    ) async {
      await showCard(tester);

      expect(button, findsNothing);
    });
  });

  testWidgets('a long press and a right click both do the card\'s long press', (
    tester,
  ) async {
    var pressed = 0;
    await showCard(tester, onLongPress: () => pressed++);

    await tester.longPress(cards);
    await tester.tap(cards, buttons: kSecondaryButton);

    expect(pressed, 2);
  });

  testWidgets(
    "a jump brings a card's row to where the first row starts, at the width the grid has then",
    (tester) async {
      // Width, card, the first card of its row: 4 columns at 800, 2 at 400.
      for (final (width, index, rowStart) in [
        (800.0, 9, 8),
        (400.0, 9, 8),
        (400.0, 6, 6),
      ]) {
        final controller = CoverGridController();
        addTearDown(controller.dispose);
        await showGrid(tester, width: width, count: 60, controller: controller);
        controller.jumpTo(0);
        await tester.pump();
        final firstRow = tester.getTopLeft(cardNamed('card 0')).dy;

        controller.jumpToIndex(index);
        await tester.pump();

        for (final card in [index, rowStart]) {
          expect(
            tester.getTopLeft(cardNamed('card $card')).dy,
            moreOrLessEquals(firstRow),
            reason: 'card $card, after a jump to card $index at $width',
          );
        }
      }
    },
  );

  testWidgets(
    'a jump to a card of the last rows scrolls as far as the grid does',
    (tester) async {
      final controller = CoverGridController();
      addTearDown(controller.dispose);
      await showGrid(tester, width: 800, count: 60, controller: controller);

      controller.jumpToIndex(59);
      await tester.pump();

      expect(controller.offset, greaterThan(0));
      expect(controller.offset, controller.position.maxScrollExtent);
      expect(cardNamed('card 59'), findsOneWidget);
    },
  );

  test('a jump before the grid is laid out does nothing', () {
    final controller = CoverGridController();
    addTearDown(controller.dispose);

    expect(() => controller.jumpToIndex(9), returnsNormally);
  });
}
