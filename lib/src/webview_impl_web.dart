// This file is only imported on web platforms (dart.library.js_interop).
// It uses a raw HtmlElementView + iframe so that:
//   1. window.parent.postMessage() from the iframe reaches the Flutter window directly.
//   2. Flutter can send JS commands back via contentWindow.postMessage().
// This avoids webview_flutter_web which does not implement addJavaScriptChannel.

import 'dart:js_interop';
import 'dart:ui_web' as ui_web;
import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;
import 'webview_common.dart';

int _viewCounter = 0;

class EChartsWebViewWeb implements EChartsWebView {
  late final String _viewId;
  web.HTMLIFrameElement? _iframe;
  JSFunction? _messageListener;

  @override
  Future<void> init(
    VoidCallback onLoaded,
    Function(String) onError,
    Function(String) onMessage,
    VoidCallback onCreated,
    String htmlContent,
  ) async {
    _viewId = 'fl_echarts_${_viewCounter++}';

    // Listen for window.parent.postMessage() calls from the iframe.
    // Store the converted JSFunction so add/remove see the same instance.
    _messageListener = ((web.Event event) {
      final data = (event as web.MessageEvent).data.dartify();
      if (data is String) {
        onMessage(data);
      }
    }).toJS;
    web.window.addEventListener('message', _messageListener);

    // Register the iframe as a Flutter platform view.
    ui_web.platformViewRegistry.registerViewFactory(_viewId, (int id) {
      final iframe =
          web.document.createElement('iframe') as web.HTMLIFrameElement
            ..src = _createBlobUrl(htmlContent);
      iframe.style.border = 'none';
      iframe.style.width = '100%';
      iframe.style.height = '100%';
      _installWheelForwarder(iframe);
      _iframe = iframe;
      return iframe;
    });

    onCreated();
    // The {type:'ready'} message arrives via postMessage once the chart is initialised.
  }

  /// Forwards wheel events from the iframe's document to the host Flutter
  /// view so the page can scroll while the cursor is over a chart.
  ///
  /// The iframe is a cross-document boundary even for blob: URLs: wheel events
  /// that happen inside it never bubble into the parent window, so Flutter's
  /// scrollables above/around the chart would otherwise freeze on hover.
  /// Blob URLs inherit the creator's origin, so [HTMLIFrameElement.contentDocument]
  /// is accessible and we can attach a capture-phase listener that re-dispatches
  /// a synthetic [WheelEvent] on the iframe element in the parent DOM. That
  /// event bubbles up through `flt-platform-view-slot` to `flutter-view`, where
  /// Flutter's pointer binding picks it up and scrolls the enclosing scrollable.
  ///
  /// Mouse/click/hover events are left alone, so echarts tooltips and click
  /// handlers keep working.
  void _installWheelForwarder(web.HTMLIFrameElement iframe) {
    final onLoad = ((web.Event _) {
      final doc = iframe.contentDocument;
      if (doc == null) return;
      final handler = ((web.Event event) {
        final wheel = event as web.WheelEvent;
        // Stop the iframe from acting on the wheel (it has no scrollable
        // content anyway, but this also blocks any default browser scroll).
        wheel.preventDefault();
        final rect = iframe.getBoundingClientRect();
        final init = web.WheelEventInit(
          deltaX: wheel.deltaX,
          deltaY: wheel.deltaY,
          deltaZ: wheel.deltaZ,
          deltaMode: wheel.deltaMode,
          clientX: (rect.left + wheel.clientX).round(),
          clientY: (rect.top + wheel.clientY).round(),
          bubbles: true,
          cancelable: true,
        );
        iframe.dispatchEvent(web.WheelEvent('wheel', init));
      }).toJS;
      doc.addEventListener(
        'wheel',
        handler,
        web.AddEventListenerOptions(capture: true, passive: false),
      );
    }).toJS;
    iframe.addEventListener('load', onLoad);
  }

  /// Creates an object URL for [content] typed as text/html and returns it.
  /// Using a Blob URL (instead of srcdoc) keeps the DOM attribute small and
  /// avoids browser limits on srcdoc content size (~1 MB for echarts).
  String _createBlobUrl(String content) {
    final parts = [content.toJS].toJS;
    final blob = web.Blob(parts, web.BlobPropertyBag(type: 'text/html'));
    return web.URL.createObjectURL(blob);
  }

  @override
  Future<void> loadHtmlString(String htmlString) async {
    final iframe = _iframe;
    if (iframe != null) {
      // Revoke previous blob URL to avoid memory leaks.
      final oldSrc = iframe.src;
      if (oldSrc.startsWith('blob:')) {
        web.URL.revokeObjectURL(oldSrc);
      }
      iframe.src = _createBlobUrl(htmlString);
    }
  }

  @override
  Future<void> runJavaScript(String script) async {
    // Post a command to the iframe; the HTML template's message listener executes it.
    final payload = <String, dynamic>{
      '_flEchartsCmd': true,
      'script': script,
    }.jsify();
    _iframe?.contentWindow?.postMessage(payload, '*'.toJS);
  }

  @override
  Widget build(BuildContext context) {
    return HtmlElementView(viewType: _viewId);
  }

  @override
  void dispose() {
    final listener = _messageListener;
    if (listener != null) {
      web.window.removeEventListener('message', listener);
      _messageListener = null;
    }
  }
}

Future<EChartsWebView> createWebView() async => EChartsWebViewWeb();
