import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'semantics_scroll_guard.dart';

const _kSemanticsTag = 'FLT-SEMANTICS';
const _kOverflowTag = 'FLT-SEMANTICS-SCROLL-OVERFLOW';
const _kHostTag = 'FLT-SEMANTICS-HOST';
const _kOverflowSelector = 'flt-semantics-scroll-overflow';
const _kHostSelector = 'flt-semantics-host';
const _kSemanticsIdSelector = 'flt-semantics[id]';
const _kScrollEvent = 'scroll';

typedef _PendingScrollRestore = ({web.Element el, double? top, double? left});

final SemanticsScrollTracker _tracker = SemanticsScrollTracker();
final Set<String> _knownScrollableIds = <String>{};

web.Element? _observedHost;
web.MutationObserver? _hostObserver;
web.MutationObserver? _bootstrapObserver;
web.EventListener? _scrollListener;

bool _isSemanticsElement(web.Element el) => el.tagName.toUpperCase() == _kSemanticsTag;

bool _isOverflowElement(web.Element el) => el.tagName.toUpperCase() == _kOverflowTag;

bool _isConnectedSemanticsWithId(web.Element el) =>
    _isSemanticsElement(el) && el.id.isNotEmpty && el.isConnected;

bool _hasDirectScrollOverflowChild(web.Element el) {
  var child = el.firstElementChild;
  while (child != null) {
    if (_isOverflowElement(child)) return true;
    child = child.nextElementSibling;
  }
  return false;
}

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
    _knownScrollableIds.remove(el.id);
  }
}

void _pruneRemovedNode(web.Node node, web.Node target) {
  if (!node.isA<web.Element>()) return;
  final el = node as web.Element;
  if (_isOverflowElement(el)) {
    _pruneOverflowTargetIfNeeded(target);
  }
  if (el.isConnected) return;
  _pruneElementIfDisconnected(el);
  if (el.childElementCount > 0) {
    _forEachElement(el.querySelectorAll(_kSemanticsIdSelector), _pruneElementIfDisconnected);
  }
}

void _pruneOverflowTargetIfNeeded(web.Node target) {
  if (!target.isA<web.Element>()) return;
  final parent = target as web.Element;
  if (_isSemanticsElement(parent) && parent.id.isNotEmpty && !_hasDirectScrollOverflowChild(parent)) {
    _knownScrollableIds.remove(parent.id);
  }
}

void _pruneRecords(JSArray<web.MutationRecord> records) {
  for (var i = 0; i < records.length; i++) {
    final record = records[i];
    _forEachNode(record.removedNodes, (node) => _pruneRemovedNode(node, record.target));
  }
}

void _addOverflowParentCandidate(web.Element overflow, Map<String, web.Element> candidates) {
  final parent = overflow.parentElement;
  if (parent == null || !_isConnectedSemanticsWithId(parent)) return;
  final id = parent.id;
  _knownScrollableIds.add(id);
  candidates.putIfAbsent(id, () => parent);
}

void _collectFromAddedNode(web.Node node, Map<String, web.Element> candidates) {
  if (!node.isA<web.Element>()) return;
  final el = node as web.Element;
  if (!el.isConnected) return;
  if (_isOverflowElement(el)) {
    _addOverflowParentCandidate(el, candidates);
    return;
  }
  if (el.childElementCount > 0) {
    _forEachElement(
      el.querySelectorAll(_kOverflowSelector),
      (overflow) => _addOverflowParentCandidate(overflow, candidates),
    );
  }
}

Map<String, web.Element> _collectAddedCandidates(JSArray<web.MutationRecord> records) {
  final candidates = <String, web.Element>{};
  for (var i = 0; i < records.length; i++) {
    _forEachNode(records[i].addedNodes, (n) => _collectFromAddedNode(n, candidates));
  }
  return candidates;
}

_PendingScrollRestore? _planCandidateRestoration(String id, web.Element el) {
  final currentTop = el.scrollTop;
  final currentLeft = el.scrollLeft;
  final restore = _tracker.offsetToRestore(id, currentTop: currentTop, currentLeft: currentLeft);
  if (restore == null) {
    if (currentTop > 0 || currentLeft > 0) {
      _tracker.recordScroll(id, top: currentTop, left: currentLeft);
    }
    return null;
  }
  final targetTop = restore.top > 0 && currentTop == 0 ? restore.top : null;
  final targetLeft = restore.left > 0 && currentLeft == 0 ? restore.left : null;
  if (targetTop == null && targetLeft == null) return null;
  return (el: el, top: targetTop, left: targetLeft);
}

List<_PendingScrollRestore> _planRestorations(Map<String, web.Element> candidates) {
  final pendingWrites = <_PendingScrollRestore>[];
  for (final entry in candidates.entries) {
    final pending = _planCandidateRestoration(entry.key, entry.value);
    if (pending != null) {
      pendingWrites.add(pending);
    }
  }
  return pendingWrites;
}

void _applyRestorations(List<_PendingScrollRestore> pendingWrites) {
  for (final write in pendingWrites) {
    if (write.top != null) {
      write.el.scrollTop = write.top!;
    }
    if (write.left != null) {
      write.el.scrollLeft = write.left!;
    }
  }
}

void _handleMutations(JSArray<web.MutationRecord> records, web.MutationObserver _) {
  if (_observedHost == null) return;
  _pruneRecords(records);
  final candidates = _collectAddedCandidates(records);
  if (candidates.isEmpty) return;
  final pendingWrites = _planRestorations(candidates);
  if (pendingWrites.isNotEmpty) {
    _applyRestorations(pendingWrites);
  }
}

void _recordInitialOverflowParent(web.Element overflow) {
  final parent = overflow.parentElement;
  if (parent == null || !_isConnectedSemanticsWithId(parent)) return;
  final id = parent.id;
  _knownScrollableIds.add(id);
  final top = parent.scrollTop;
  final left = parent.scrollLeft;
  if (top > 0 || left > 0) {
    _tracker.recordScroll(id, top: top, left: left);
  }
}

void _snapshotInitialScrollables(web.Element host) {
  if (host.childElementCount == 0) return;
  _forEachElement(host.querySelectorAll(_kOverflowSelector), _recordInitialOverflowParent);
}

void _onHostScroll(web.Event event) {
  final target = event.target;
  if (target == null || !target.isA<web.Element>()) return;
  final el = target as web.Element;
  if (!_isConnectedSemanticsWithId(el)) return;
  final id = el.id;
  if (!_knownScrollableIds.contains(id)) {
    if (!_hasDirectScrollOverflowChild(el)) return;
    _knownScrollableIds.add(id);
  }
  _tracker.recordScroll(id, top: el.scrollTop, left: el.scrollLeft);
}

void _attachToHost(web.Element host) {
  _observedHost = host;
  _scrollListener = _onHostScroll.toJS;
  host.addEventListener(
    _kScrollEvent,
    _scrollListener,
    web.AddEventListenerOptions(capture: true, passive: true),
  );

  _hostObserver = web.MutationObserver(_handleMutations.toJS)
    ..observe(host, web.MutationObserverInit(childList: true, subtree: true));
  _snapshotInitialScrollables(host);
}

web.Element? _findHostInNode(web.Node node) {
  if (!node.isA<web.Element>()) return null;
  final el = node as web.Element;
  if (el.tagName.toUpperCase() == _kHostTag) return el;
  if (el.childElementCount > 0) {
    return el.querySelector(_kHostSelector);
  }
  return null;
}

web.Element? _findHostInNodes(web.NodeList nodes) {
  for (var i = 0; i < nodes.length; i++) {
    final node = nodes.item(i);
    if (node == null) continue;
    final found = _findHostInNode(node);
    if (found != null) return found;
  }
  return null;
}

web.Element? _findSemanticsHostInRecords(JSArray<web.MutationRecord> records) {
  for (var i = 0; i < records.length; i++) {
    final found = _findHostInNodes(records[i].addedNodes);
    if (found != null) return found;
  }
  return null;
}

void installWebSemanticsScrollGuard() {
  if (_hostObserver != null || _bootstrapObserver != null) return;
  final host = web.document.querySelector(_kHostSelector);
  if (host != null) {
    _attachToHost(host);
    return;
  }
  final root = web.document.documentElement ?? web.document.body;
  if (root == null) return;
  _bootstrapObserver = web.MutationObserver((JSArray<web.MutationRecord> records, web.MutationObserver obs) {
    final found = _findSemanticsHostInRecords(records);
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
    _observedHost!.removeEventListener(
      _kScrollEvent,
      _scrollListener,
      web.EventListenerOptions(capture: true),
    );
  }
  _scrollListener = null;
  _observedHost = null;
  _knownScrollableIds.clear();
  _tracker.clear();
}
