import 'dart:async';

import 'package:attendx/core/design.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('opening a workspace before Scaffold uses normal text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final request = Completer<String>();
    await tester.pumpWidget(
      MaterialApp(
        theme: attendxTheme(Brightness.light),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2), disableAnimations: true),
          child: child!,
        ),
        home: AsyncContent<String>(
          future: request.future,
          loadingScene: LoadingScene.workspace,
          retry: () {},
          builder: (value) => Scaffold(body: Text(value)),
        ),
      ),
    );

    final label = find.text('Opening your workspace');
    expect(label, findsOneWidget);
    final rendered = tester
        .widget<RichText>(
          find.descendant(of: label, matching: find.byType(RichText)),
        )
        .text
        .style!;
    expect(rendered.decoration, isNot(TextDecoration.underline));
    expect(rendered.fontSize, lessThan(22));
    expect(tester.getSize(label).width, lessThanOrEqualTo(280));
    expect(tester.takeException(), isNull);
    request.complete('Workspace ready');
    await tester.pumpAndSettle();
    expect(find.text('Workspace ready'), findsOneWidget);
  });

  testWidgets('section loading states have distinct labels and icons', (
    tester,
  ) async {
    for (final scene in [
      LoadingScene.timetable,
      LoadingScene.reports,
      LoadingScene.inbox,
      LoadingScene.backup,
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: attendxTheme(Brightness.dark),
          home: Scaffold(body: AttendxLoading(scene)),
        ),
      );
      expect(find.text(scene.label), findsOneWidget);
      expect(find.byIcon(scene.icon), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('a workspace request can retry before the Scaffold exists', (
    tester,
  ) async {
    var retried = false;
    final request = Completer<String>();
    await tester.pumpWidget(
      MaterialApp(
        home: AsyncContent<String>(
          future: request.future,
          loadingScene: LoadingScene.workspace,
          retry: () => retried = true,
          builder: Text.new,
        ),
      ),
    );
    request.completeError(StateError('Unavailable in test'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Try again'));
    expect(retried, isTrue);
    expect(tester.takeException(), isNull);
  });
}
