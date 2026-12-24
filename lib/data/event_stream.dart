import 'dart:async';
import 'dart:convert';

import 'package:bookserver/data/api_client.dart';

/// Four of the server's keep-alives, 10 s apart, may go missing before an event stream counts as
/// lost.
const eventStreamTimeout = Duration(seconds: 45);

/// Opens the event stream at [path], once its answer's head has come; [read] as [eventsIn] takes
/// it.
Future<Stream<T>> openEventStream<T extends Object>(
  ApiClient client,
  String path, {
  required String bearer,
  required T? Function(String name, String data) read,
}) async {
  final response = await client
      .withTimeout(eventStreamTimeout)
      .stream(
        path,
        bearer: bearer,
        // A compressing proxy would hold the events back to fill its buffer.
        headers: {'accept': 'text/event-stream', 'accept-encoding': 'identity'},
      );
  return eventsIn(response.stream, read);
}

/// The events in [body], a `text/event-stream`, each as [read] makes it of its name and data;
/// keep-alives and events [read] answers null for are passed over. Cancelling it cancels [body],
/// which closes its connection.
// Not an `async*` generator: one waiting inside `await for` sees a cancel only at its next event.
Stream<T> eventsIn<T extends Object>(
  Stream<List<int>> body,
  T? Function(String name, String data) read,
) {
  String? name;
  final data = <String>[];
  return body
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .transform(
        StreamTransformer<String, T>.fromHandlers(
          handleData: (line, sink) {
            if (line.isEmpty) {
              final event = name;
              final text = data.join('\n');
              name = null;
              data.clear();
              if (event == null || text.isEmpty) {
                return;
              }
              try {
                if (read(event, text) case final known?) {
                  sink.add(known);
                }
              } on FormatException catch (error, stack) {
                sink.addError(error, stack);
              }
              return;
            }
            if (line.startsWith(':')) {
              return;
            }
            final colon = line.indexOf(':');
            final field = colon < 0 ? line : line.substring(0, colon);
            var value = colon < 0 ? '' : line.substring(colon + 1);
            if (value.startsWith(' ')) {
              value = value.substring(1);
            }
            switch (field) {
              case 'event':
                name = value;
              case 'data':
                data.add(value);
            }
          },
        ),
      );
}
