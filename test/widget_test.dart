import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heiyao_client/main.dart';

void main() {
  testWidgets('application renders the connect screen', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: App()));
    await tester.pump();

    expect(find.text('黑曜网络'), findsWidgets);
  });
}
