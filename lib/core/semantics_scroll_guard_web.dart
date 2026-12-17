import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'semantics_scroll_guard.dart';

final SemanticsScrollTracker _tracker = SemanticsScrollTracker();

web.Element? _observedHost;
web.MutationObserver? _hostObserver;
web.MutationObserver? _bootstrapObserver;
web.EventListener? _scrollListener;

bool _isSemanticsElement(web.Element el) => el.tagName.toUpperCase() == 'FLT-SEMANTICS';

bool _isScrollableSemantics(web.Element el) =>
    _isSemanticsElement(el) &&
    el.id.isNotEmpty &&
    el.isConnected &&
    el.querySelector(':scope > flt-semantics-scroll-overflow') != null;

void _forEachNode(web.NodeList nodes, void Function(web.Node) fn) {
  for (var i = 0; i < nodes.length; i++) {
    final node = nodes.item(i);
    if (node != null) fn(node);
  }
}

void _forEachElement(web.NodeList nodes, void Function(web.Element) fn) {
  _forEachNode(nodes, (node) {
    if (node.isA<web.Element>()) fn(node as web.Element);
  });
}

void _pruneElementIfDisconnected(web.Element el) {
  if (!el.isConnected && el.id.isNotEmpty) {
    _tracker.pruneDisconnected(el.id);
  }
}

void _pruneRemovedNode(web.Node node) {
  if (!node.isA<web.Element>()) return;
  final el = node as web.Element;
  if (el.isConnected) return;
  _pruneElementIfDisconnected(el);
  _forEachElement(el.querySelectorAll('flt-semantics[id]'), _pruneElementIfDisconnected);
}

void _restoreContainerIfReset(web.Element el, Set<String> restoredIds) {
  if (!_isScrollableSemantics(el)) return;
  final id = el.id;
  if (restoredIds.contains(id)) return;
  final currentTop = el.scrollTop;
  final currentLeft = el.scrollLeft;
  final restore = _tracker.offsetToRestore(id, currentTop: currentTop, currentLeft: currentLeft);
  if (restore == null) return;
  if (restore.top > 0 && currentTop == 0) {
    el.scrollTop = restore.top;
  }
  if (restore.left > 0 && currentLeft == 0) {
    el.scrollLeft = restore.left;
  }
  restoredIds.add(id);
}

void _inspectAddedNode(web.Node node, Set<String> restoredIds) {
  if (!node.isA<web.Element>()) return;
  final el = node as web.Element;
  if (!el.isConnected) return;
  _restoreContainerIfReset(el, restoredIds);
  _forEachElement(el.querySelectorAll('flt-semantics-scroll-overflow'), (overflow) {
    final parent = overflow.parentElement;
    if (parent != null) _restoreContainerIfReset(parent, restoredIds);
  });
}

void _recordScrollableIfUnrestored(web.Element overflow, Set<String> restoredIds) {
  final parent = overflow.parentElement;
  if (parent == null || !_isScrollableSemantics(parent)) return;
  final id = parent.id;
  if (restoredIds.contains(id)) return;
  final top = parent.scrollTop;
  final left = parent.scrollLeft;
  if (top > 0 || left > 0) {
    _tracker.recordScroll(id, top: top, left: left);
  }
}

void _snapshotRemainingScrollables(web.Element host, Set<String> restoredIds) {
  _forEachElement(
    host.querySelectorAll('flt-semantics-scroll-overflow'),
    (overflow) => _recordScrollableIfUnrestored(overflow, restoredIds),
  );
}

void _pruneRecords(JSArray<web.MutationRecord> records) {
  for (var i = 0; i < records.length; i++) {
    _forEachNode(records[i].removedNodes, _pruneRemovedNode);
  }
}

void _restoreRecords(JSArray<web.MutationRecord> records, Set<String> restoredIds) {
  for (var i = 0; i < records.length; i++) {
    _forEachNode(records[i].addedNodes, (n) => _inspectAddedNode(n, restoredIds));
  }
}

void _handleMutations(JSArray<web.MutationRecord> records, web.MutationObserver _) {
  final host = _observedHost;
  if (host == null) return;
  _pruneRecords(records);
  final restoredIds = <String>{};
  _restoreRecords(records, restoredIds);
  _snapshotRemainingScrollables(host, restoredIds);
}

void _attachToHost(web.Element host) {
  _observedHost = host;
  _scrollListener = ((web.Event event) {
    final target = event.target;
    if (target == null || !target.isA<web.Element>()) return;
    final el = target as web.Element;
    if (_isScrollableSemantics(el)) {
      _tracker.recordScroll(el.id, top: el.scrollTop, left: el.scrollLeft);
    }
  }).toJS;
  host.addEventListener('scroll', _scrollListener, true.toJS);

  _hostObserver = web.MutationObserver(_handleMutations.toJS)
    ..observe(host, web.MutationObserverInit(childList: true, subtree: true));
  _snapshotRemainingScrollables(host, const {});
}

void installWebSemanticsScrollGuard() {
  if (_hostObserver != null || _bootstrapObserver != null) return;
  final host = web.document.querySelector('flt-semantics-host');
  if (host != null) {
    _attachToHost(host);
    return;
  }
  final root = web.document.documentElement ?? web.document.body;
  if (root == null) return;
  _bootstrapObserver = web.MutationObserver((JSArray<web.MutationRecord> _, web.MutationObserver obs) {
    final found = web.document.querySelector('flt-semantics-host');
    if (found == null) return;
    obs.disconnect();
    _bootstrapObserver = null;
    if (_hostObserver == null) {
      _attachToHost(found);
    }
  }.toJS)
    ..observe(root, web.MutationObserverInit(childList: true, subtree: true));
}

void disposeWebSemanticsScrollGuard() {
  _bootstrapObserver?.disconnect();
  _bootstrapObserver = null;
  _hostObserver?.disconnect();
  _hostObserver = null;
  if (_observedHost != null && _scrollListener != null) {
    _observedHost!.removeEventListener('scroll', _scrollListener, true.toJS);
  }
  _scrollListener = null;
  _observedHost = null;
  _tracker.clear();
}
