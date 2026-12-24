import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../diff/diff_layout.dart';
import '../diff/diff_parser.dart';
import '../models/app_settings.dart';
import '../models/diagram.dart';
import '../models/ids.dart';
import '../models/review.dart';
import '../services/review_repository.dart';
import 'patch_model.dart';
import 'scroll_memory.dart';
import 'sync_merge.dart';
import 'view_history.dart';
import 'viewed_file.dart';

/// Owns one open review: its patches (parsed lazily, off-thread), comments,
/// markdown panels and per-pane view state. Persists with a short debounce.
class WorkspaceController extends ChangeNotifier {
  WorkspaceController({required this.repo, required this.review, required this.highlight, this.onSaved}) {
    for (final p in review.patches) {
      _parse(p);
    }
    if (review.patches.isNotEmpty) _visible.add(review.patches.first.id);
    _base = ReviewSnapshot.of(review);
    // Changes made by other processes (the MCP server) while it's open.
    _external = repo.changes.listen((c) {
      final fresh = c.review;
      if (c.id == review.id && fresh != null && !_disposed) applyExternal(fresh);
    });
  }

  final ReviewRepository repo;
  final Review review;

  /// Called after each persisted save (e.g. to refresh the reviews list).
  final VoidCallback? onSaved;
  bool highlight;

  final Map<String, PatchModel> _models = {};
  final Map<String, Future<void>> _parsing = {};
  final List<String> _visible = [];
  final Map<String, Set<int>> _collapsed = {};
  final Set<String> _collapsedInit = {};
  final Map<String, _LayoutCacheEntry> _layoutCache = {};
  int _commentsVersion = 0;

  /// Inline cards shown in their closed form. A comment has one card per file
  /// it touches and each is hidden on its own. View state, like [_collapsed]:
  /// not saved with the review.
  final Set<CommentCardKey> _hiddenCards = {};
  int _hiddenVersion = 0;
  Timer? _saveTimer;
  bool _disposed = false;

  /// What the file looked like the last time we read or wrote it.
  late ReviewSnapshot _base;
  StreamSubscription<ReviewChange>? _external;

  bool leftOpen = false;
  bool rightOpen = true;

  /// One of [tabContext], [tabComments], [tabDiff], [tabFiles].
  int leftTab = tabContext;

  /// Tabs of the left panel.
  static const int tabContext = 0, tabComments = 1, tabDiff = 2, tabFiles = 3;

  /// A line a pane should scroll to on its next build (see [reveal]).
  LineKey? _pendingReveal;
  bool _pendingRevealIfNeeded = false;
  String? _pendingRevealComment;

  /// What the workspace shows (the diff, a file of the folder, the
  /// references of a comment, the diagrams or the "Finalizar review"
  /// screen) and what it goes back to when that is closed. View state: not
  /// saved with the review. Jumping into the diff ([reveal]) clears it.
  final ViewHistory<WorkspacePage> _pages = ViewHistory(const DiffPage());

  /// Last scroll offset of each view, restored when it is shown again.
  final ScrollMemory scrollMemory = ScrollMemory();

  String? _selectedDiagramId;

  /// Files of the folder open in tabs, in tab order (see [openFile]). The
  /// history has a single [FilePage] for all of them: the tab on screen.
  /// Their contents are kept only while that page is in the history.
  final List<_OpenFile> _files = [];
  int _fileVersions = 0;

  /// A line of the opened file its view should scroll to: (line, column).
  (int, int)? _pendingFileLine;

  /// Line briefly highlighted after a jump (see [reveal]'s `flash`).
  LineKey? _flashKey;
  int _flashVersion = 0;
  Timer? _flashTimer;

  // ---------------------------------------------------------------- patches

  List<PatchEntry> get patches => review.patches;
  List<String> get visiblePatchIds => _visible;
  PatchModel? model(String patchId) => _models[patchId];
  PatchEntry? entry(String id) {
    for (final p in review.patches) {
      if (p.id == id) return p;
    }
    return null;
  }

  void _parse(PatchEntry p) {
    _parsing[p.id] = parsePatchAsync(p.raw, highlight: highlight).then((parsed) {
      if (_disposed) return;
      final current = entry(p.id);
      if (current == null) return;
      _models[p.id] = PatchModel(current, parsed);
      _parsing.remove(p.id);
      // Files already marked as viewed start collapsed (GitHub behaviour).
      if (!_collapsedInit.contains(p.id)) {
        _collapsedInit.add(p.id);
        final s = _collapsed.putIfAbsent(p.id, () => {});
        for (var f = 0; f < parsed.files.length; f++) {
          if (review.viewedFiles.contains(Review.viewedKey(p.id, parsed.files[f].path))) s.add(f);
        }
      }
      _layoutCache.remove(p.id);
      notifyListeners();
    });
  }

  /// Re-parse everything (e.g. when syntax highlighting is toggled).
  void setHighlight(bool v) {
    if (v == highlight) return;
    highlight = v;
    for (final p in review.patches) {
      _parse(p);
    }
  }

  PatchEntry addPatch(String name, String raw) {
    final p = PatchEntry(
      id: newId(),
      name: name.trim().isEmpty ? nextPatchName(patches.map((e) => e.name)) : name.trim(),
      raw: raw,
      createdAt: DateTime.now(),
    );
    review.patches.add(p);
    _parse(p);
    _visible
      ..clear()
      ..add(p.id);
    _changed();
    return p;
  }

  String get suggestedPatchName => nextPatchName(patches.map((e) => e.name));

  void renamePatch(String id, String name) {
    final i = review.patches.indexWhere((p) => p.id == id);
    if (i < 0 || name.trim().isEmpty) return;
    review.patches[i] = review.patches[i].copyWith(name: name.trim());
    _models[id]?.entry = review.patches[i];
    _changed();
  }

  void removePatch(String id) {
    review.patches.removeWhere((p) => p.id == id);
    _models.remove(id);
    _collapsed.remove(id);
    _layoutCache.remove(id);
    _hiddenCards.removeWhere((k) => k.$1 == id);
    _visible.remove(id);
    review.viewedFiles.removeWhere((k) => k.startsWith('$id|'));
    if (_visible.isEmpty && review.patches.isNotEmpty) _visible.add(review.patches.first.id);
    // Drop anchors pointing at the removed patch; drop comments left empty.
    for (var i = review.comments.length - 1; i >= 0; i--) {
      final c = review.comments[i];
      final anchors = [
        for (final a in c.anchors)
          if (a.patchId != id) a,
      ];
      if (anchors.isEmpty) {
        review.comments.removeAt(i);
      } else if (anchors.length != c.anchors.length) {
        review.comments[i] = c.copyWith(anchors: anchors);
      }
    }
    _commentsVersion++;
    _changed();
  }

  void reorderPatch(int oldIndex, int newIndex) {
    if (newIndex > oldIndex) newIndex--;
    review.patches.insert(newIndex, review.patches.removeAt(oldIndex));
    _visible.sort((a, b) => _patchIndex(a).compareTo(_patchIndex(b)));
    _changed();
  }

  int _patchIndex(String id) => review.patches.indexWhere((p) => p.id == id);

  /// Plain click shows a single patch; ctrl+click toggles it side by side.
  void showPatch(String id, {bool additive = false}) {
    if (additive) {
      if (_visible.contains(id)) {
        if (_visible.length > 1) _visible.remove(id);
      } else {
        _visible.add(id);
        _visible.sort((a, b) => _patchIndex(a).compareTo(_patchIndex(b)));
      }
    } else {
      _visible
        ..clear()
        ..add(id);
    }
    notifyListeners();
  }

  // --------------------------------------------------------------- layout

  Set<int> collapsedFiles(String patchId) => _collapsed[patchId] ?? const {};

  void toggleFile(String patchId, int file) {
    final s = _collapsed.putIfAbsent(patchId, () => {});
    if (!s.remove(file)) s.add(file);
    _layoutCache.remove(patchId);
    notifyListeners();
  }

  void setAllCollapsed(String patchId, bool collapsed) {
    final m = _models[patchId];
    if (m == null) return;
    _collapsed[patchId] = collapsed ? {for (var i = 0; i < m.parsed.files.length; i++) i} : {};
    _layoutCache.remove(patchId);
    notifyListeners();
  }

  // ---------------------------------------------------------------- viewed

  bool isViewed(String patchId, int file) {
    final m = _models[patchId];
    if (m == null || file < 0 || file >= m.parsed.files.length) return false;
    return review.viewedFiles.contains(Review.viewedKey(patchId, m.parsed.files[file].path));
  }

  int viewedCount(String patchId) {
    final m = _models[patchId];
    if (m == null) return 0;
    var n = 0;
    for (final f in m.parsed.files) {
      if (review.viewedFiles.contains(Review.viewedKey(patchId, f.path))) n++;
    }
    return n;
  }

  /// Marking a file as viewed collapses it; unmarking expands it again.
  void setViewed(String patchId, int file, bool viewed) {
    final m = _models[patchId];
    if (m == null || file < 0 || file >= m.parsed.files.length) return;
    final key = Review.viewedKey(patchId, m.parsed.files[file].path);
    final changed = viewed ? review.viewedFiles.add(key) : review.viewedFiles.remove(key);
    if (!changed) return;
    final s = _collapsed.putIfAbsent(patchId, () => {});
    viewed ? s.add(file) : s.remove(file);
    _layoutCache.remove(patchId);
    _changed();
  }

  /// Cached: rebuilt only when the mode, font, collapsed set or comments
  /// change, or when [commentWidth] (the text width of inline comments,
  /// measured by [commentExtent]) changes and the patch has comments.
  DiffLayout? layout(
    String patchId,
    DiffMode mode,
    DiffMetrics metrics, {
    double commentWidth = 0,
    double Function(ReviewComment comment, double width)? commentExtent,
  }) {
    final m = _models[patchId];
    if (m == null) return null;
    final c = _layoutCache[patchId];
    if (c != null &&
        c.mode == mode &&
        c.fontSize == metrics.fontSize &&
        c.commentsVersion == _commentsVersion &&
        (c.commentWidth == commentWidth || !c.layout.hasComments)) {
      return c.layout;
    }
    final l = buildDiffLayout(
      patchId: patchId,
      patch: m.parsed,
      mode: mode,
      metrics: metrics,
      collapsedFiles: collapsedFiles(patchId),
      commentsByLine: _commentsByLine(m),
      commentExtent: commentExtent == null
          ? null
          : (id, file) {
              if (isCommentHidden(patchId, m.parsed.files[file].path, id)) return DiffMetrics.hiddenComment;
              final cm = comment(id);
              return cm == null ? DiffMetrics.comment : commentExtent(cm, commentWidth);
            },
    );
    _layoutCache[patchId] = _LayoutCacheEntry(mode, metrics.fontSize, _commentsVersion, commentWidth, l);
    return l;
  }

  Map<LineKey, List<String>> _commentsByLine(PatchModel m) {
    final out = <LineKey, List<String>>{};
    for (final c in review.comments) {
      for (final a in c.anchors) {
        if (a.patchId != m.id) continue;
        final k = m.keyFor(a);
        if (k != null) (out[k] ??= []).add(c.id);
      }
    }
    return out;
  }

  /// Line keys that have at least one comment (for the gutter marker).
  Set<LineKey> commentedKeys(String patchId) {
    final c = _layoutCache[patchId];
    if (c != null && c.commentsVersion == _commentsVersion && c.commented != null) return c.commented!;
    final m = _models[patchId];
    if (m == null) return const {};
    final s = _commentsByLine(m).keys.toSet();
    if (c != null && c.commentsVersion == _commentsVersion) c.commented = s;
    return s;
  }

  // -------------------------------------------------------------- comments

  int get commentsVersion => _commentsVersion;
  List<ReviewComment> get comments => review.comments;

  ReviewComment? comment(String id) {
    for (final c in review.comments) {
      if (c.id == id) return c;
    }
    return null;
  }

  // ------------------------------------------------------- hidden comments

  /// Changes whenever some inline card is hidden or shown.
  int get hiddenVersion => _hiddenVersion;

  bool isCommentHidden(String patchId, String path, String commentId) =>
      _hiddenCards.contains((patchId, path, commentId));

  /// Inline cards of the whole review, or only those of one file of a patch.
  Set<CommentCardKey> _cards({String? patchId, String? path}) => {
    for (final c in review.comments)
      for (final a in c.anchors)
        if ((patchId == null || a.patchId == patchId) && (path == null || a.path == path)) (a.patchId, a.path, c.id),
  };

  bool _allHidden(Set<CommentCardKey> cards) => cards.isNotEmpty && _hiddenCards.containsAll(cards);

  /// Every comment of the review is hidden (false when there are none).
  bool get allCommentsHidden => _allHidden(_cards());

  /// Every comment of the file is hidden (false when it has none).
  bool fileCommentsHidden(String patchId, String path) => _allHidden(_cards(patchId: patchId, path: path));

  /// Hides every comment of the review; if they all are already, shows them.
  void toggleAllComments() => _toggleCards(_cards());

  /// Same as [toggleAllComments] for the comments of one file.
  void toggleFileComments(String patchId, String path) => _toggleCards(_cards(patchId: patchId, path: path));

  void toggleCommentHidden(String patchId, String path, String commentId) => _toggleCards({(patchId, path, commentId)});

  void _toggleCards(Set<CommentCardKey> cards) {
    if (cards.isEmpty) return;
    _allHidden(cards) ? _hiddenCards.removeAll(cards) : _hiddenCards.addAll(cards);
    _hiddenChanged();
    notifyListeners();
  }

  void _hiddenChanged() {
    _hiddenVersion++;
    _layoutCache.clear();
  }

  List<LineAnchor> anchorsFor(Iterable<LineKey> keys) {
    final out = <LineAnchor>[];
    for (final k in keys) {
      final m = _models[k.$1];
      if (m != null) out.add(m.anchorFor(k));
    }
    return out;
  }

  List<LineKey> keysFor(ReviewComment c) {
    final out = <LineKey>[];
    for (final a in c.anchors) {
      final k = _models[a.patchId]?.keyFor(a);
      if (k != null) out.add(k);
    }
    return out;
  }

  void addComment(Iterable<LineKey> keys, List<String> labelIds, String text) {
    final now = DateTime.now();
    review.comments.add(
      ReviewComment(
        id: newId(),
        anchors: anchorsFor(keys),
        labelIds: labelIds,
        text: text,
        createdAt: now,
        updatedAt: now,
      ),
    );
    _commentsVersion++;
    _changed();
  }

  void updateComment(String id, Iterable<LineKey> keys, List<String> labelIds, String text) {
    final i = review.comments.indexWhere((c) => c.id == id);
    if (i < 0) return;
    review.comments[i] = review.comments[i].copyWith(anchors: anchorsFor(keys), labelIds: labelIds, text: text);
    _commentsVersion++;
    _changed();
  }

  void restoreComment(ReviewComment c, int index) {
    review.comments.insert(index.clamp(0, review.comments.length), c);
    _commentsVersion++;
    _changed();
  }

  void setDismissed(String id, bool dismissed) {
    final i = review.comments.indexWhere((c) => c.id == id);
    if (i < 0) return;
    review.comments[i] = review.comments[i].copyWith(dismissed: dismissed);
    _commentsVersion++;
    _changed();
  }

  /// Edits labels / text without touching the anchors (used outside the diff).
  void updateCommentContent(String id, List<String> labelIds, String text) {
    final i = review.comments.indexWhere((c) => c.id == id);
    if (i < 0) return;
    review.comments[i] = review.comments[i].copyWith(labelIds: labelIds, text: text);
    _commentsVersion++;
    _changed();
  }

  /// Comments touching [patchId], ordered by where they first appear in it.
  List<ReviewComment> commentsInPatch(String patchId, {bool includeDismissed = true}) {
    final m = _models[patchId];
    final withPos = <(ReviewComment, int)>[];
    for (final c in review.comments) {
      if (!includeDismissed && c.dismissed) continue;
      var best = -1;
      for (final a in c.anchors) {
        if (a.patchId != patchId) continue;
        final k = m?.keyFor(a);
        // +1 so whole-file keys (-1) sort first within their file.
        final pos = k == null ? 1 << 50 : (k.$2 << 40) | ((k.$3 + 1) << 20) | (k.$4 + 1);
        if (best < 0 || pos < best) best = pos;
      }
      if (best >= 0) withPos.add((c, best));
    }
    withPos.sort((a, b) => a.$2.compareTo(b.$2));
    return [for (final e in withPos) e.$1];
  }

  /// First line of [c] inside [patchId] (or anywhere if null).
  LineKey? firstKeyOf(ReviewComment c, [String? patchId]) {
    LineKey? best;
    for (final k in keysFor(c)) {
      if (patchId != null && k.$1 != patchId) continue;
      if (best == null ||
          (k.$1 == best.$1 &&
              (k.$2 < best.$2 || (k.$2 == best.$2 && (k.$3 < best.$3 || (k.$3 == best.$3 && k.$4 < best.$4)))))) {
        best = k;
      }
    }
    return best;
  }

  /// Makes the line's patch visible, expands its file and asks the pane to
  /// scroll there. With [ifNeeded] the pane only scrolls if the line is off
  /// screen; with [commentId] it scrolls to that comment's inline card.
  /// [commentId] or [showComment] (which keeps scrolling to the line) also
  /// open the comment's card in that file if it was hidden.
  ///
  /// Navigating into the diff closes the references panel; with [flash] the
  /// line is highlighted for a moment once it is on screen.
  void reveal(LineKey k, {bool ifNeeded = false, String? commentId, String? showComment, bool flash = false}) {
    _showPage(const DiffPage());
    if (flash && !k.isFile) {
      _flashKey = k;
      _flashVersion++;
      _flashTimer?.cancel();
      _flashTimer = Timer(flashDuration + const Duration(milliseconds: 600), () {
        _flashKey = null;
        if (!_disposed) notifyListeners();
      });
    }
    final open = commentId ?? showComment;
    final path = _models[k.$1]?.parsed.files[k.$2].path;
    if (open != null && path != null && _hiddenCards.remove((k.$1, path, open))) _hiddenChanged();
    if (!_visible.contains(k.$1)) {
      _visible
        ..clear()
        ..add(k.$1);
    }
    if (_collapsed[k.$1]?.remove(k.$2) ?? false) _layoutCache.remove(k.$1);
    _pendingReveal = k;
    _pendingRevealIfNeeded = ifNeeded;
    _pendingRevealComment = commentId;
    notifyListeners();
  }

  /// How long the highlight of a [reveal] with `flash` takes to fade out.
  static const Duration flashDuration = Duration(milliseconds: 1400);

  /// The line being highlighted after a jump, if any.
  LineKey? get flashKey => _flashKey;

  /// Changes with every new flash (restarts the fade on the same line).
  int get flashVersion => _flashVersion;

  // ------------------------------------------------------------ navigation

  /// The view on screen. Views whose subject is gone (a deleted comment, a
  /// file of a folder that was closed) are dropped from the history first.
  WorkspacePage get page {
    _pages.removeWhere(_isStale);
    return _pages.current;
  }

  bool _isStale(WorkspacePage p) => switch (p) {
    ReferencesPage(:final commentId) => comment(commentId) == null,
    FilePage() => review.folder == null,
    _ => false,
  };

  /// Shows [p] over the current view (or, for the diff, goes back to it);
  /// closing it later goes back to what is on screen now.
  void _showPage(WorkspacePage p) {
    _pages.open(p);
    _releaseFiles();
  }

  /// Opens [p] unless it is already on screen.
  void _openPage(WorkspacePage p, bool Function(WorkspacePage current) isSame) {
    if (isSame(page)) return;
    _showPage(p);
    notifyListeners();
  }

  /// Closes the view on screen, back to the one that was showing before it
  /// was opened (in the end, the diff). With several files open it closes
  /// only the tab on screen. False when the diff is on screen.
  bool back() {
    // Reading [page] drops stale views, so going back lands on a live one.
    if (page case FilePage(:final path)) {
      closeFile(path);
      return true;
    }
    if (!_pages.back()) return false;
    _pendingFileLine = null;
    notifyListeners();
    return true;
  }

  /// Closes the views [test] matches wherever they are in the history; back
  /// to the one under it if it was on screen.
  void _close(bool Function(WorkspacePage p) test) {
    final onScreen = test(page);
    if (!_pages.removeWhere(test)) return;
    _releaseFiles();
    if (onScreen) _pendingFileLine = null;
    notifyListeners();
  }

  // ---------------------------------------------------- references panel

  /// The comment shown in the references panel, if it is on screen.
  ReviewComment? get referencesComment => switch (page) {
    ReferencesPage(:final commentId) => comment(commentId),
    _ => null,
  };

  bool get referencesOpen => referencesComment != null;

  /// Opens (or switches) the references panel over the diff area.
  void openReferences(String commentId) =>
      _openPage(ReferencesPage(commentId), (p) => p is ReferencesPage && p.commentId == commentId);

  /// Closes the panel, back to what was showing before; the panes under it
  /// were never touched, so they stay where they were.
  void closeReferences() => _close((p) => p is ReferencesPage);

  // ------------------------------------------------------ finalize screen

  bool get finalizing => page is FinalizePage;

  /// Shows the "Finalizar review" screen; [closeFinalize] goes back to the
  /// view that was on screen.
  void openFinalize() => _openPage(const FinalizePage(), (p) => p is FinalizePage);

  void closeFinalize() => _close((p) => p is FinalizePage);

  // -------------------------------------------------------------- diagrams

  List<ReviewDiagram> get diagrams => review.diagrams;
  bool get diagramsOpen => page is DiagramsPage;

  ReviewDiagram? diagram(String id) {
    for (final d in review.diagrams) {
      if (d.id == id) return d;
    }
    return null;
  }

  /// The diagram on screen: the selected one, else the first.
  ReviewDiagram? get selectedDiagram {
    final id = _selectedDiagramId;
    return (id == null ? null : diagram(id)) ?? review.diagrams.firstOrNull;
  }

  void toggleDiagrams() => diagramsOpen ? closeDiagrams() : openDiagrams();

  void openDiagrams({String? select}) {
    final changed = select != null && diagram(select) != null && select != _selectedDiagramId;
    if (changed) _selectedDiagramId = select;
    if (diagramsOpen) {
      if (changed) notifyListeners();
      return;
    }
    _showPage(const DiagramsPage());
    notifyListeners();
  }

  /// Back to what was showing before the diagrams were opened.
  void closeDiagrams() => _close((p) => p is DiagramsPage);

  void selectDiagram(String id) {
    if (_selectedDiagramId == id) return;
    _selectedDiagramId = id;
    notifyListeners();
  }

  ReviewDiagram addDiagram(String title, String source) {
    final now = DateTime.now();
    final d = ReviewDiagram(
      id: newId(),
      title: title.trim().isEmpty ? 'Diagrama ${review.diagrams.length + 1}' : title.trim(),
      source: source,
      createdAt: now,
      updatedAt: now,
    );
    review.diagrams.add(d);
    _selectedDiagramId = d.id;
    _changed();
    return d;
  }

  void renameDiagram(String id, String title) {
    final i = review.diagrams.indexWhere((d) => d.id == id);
    if (i < 0 || title.trim().isEmpty) return;
    review.diagrams[i] = review.diagrams[i].copyWith(title: title.trim());
    _changed();
  }

  /// Saves the source while it is being typed. The editor renders its own
  /// text, so listeners are only told when the kind (tab icon) changes.
  void setDiagramSource(String id, String source) {
    final i = review.diagrams.indexWhere((d) => d.id == id);
    if (i < 0 || review.diagrams[i].source == source) return;
    final before = review.diagrams[i].kind;
    review.diagrams[i] = review.diagrams[i].copyWith(source: source);
    if (review.diagrams[i].kind != before) notifyListeners();
    _scheduleSave();
  }

  void deleteDiagram(String id) {
    final i = review.diagrams.indexWhere((d) => d.id == id);
    if (i < 0) return;
    review.diagrams.removeAt(i);
    if (_selectedDiagramId == id) {
      _selectedDiagramId = review.diagrams.isEmpty ? null : review.diagrams[math.min(i, review.diagrams.length - 1)].id;
    }
    _changed();
  }

  void reorderDiagram(int oldIndex, int newIndex) {
    if (newIndex > oldIndex) newIndex--;
    review.diagrams.insert(newIndex, review.diagrams.removeAt(oldIndex));
    _changed();
  }

  (LineKey, bool, String?)? takeReveal(String patchId) {
    final k = _pendingReveal;
    if (k == null || k.$1 != patchId) return null;
    _pendingReveal = null;
    return (k, _pendingRevealIfNeeded, _pendingRevealComment);
  }

  /// Jumps to file [file] of [patchId] (expanding it).
  void revealFile(String patchId, int file) => reveal(fileKey(patchId, file));

  // ------------------------------------------------- go-to-file menu (Ctrl+P)

  /// Each pane's "Ir a archivo" menu opener, by patch id.
  final Map<String, VoidCallback> _fileMenus = {};

  /// The pane the pointer was last over: the target of Ctrl+P.
  String? _activePane;

  void registerFileMenu(String patchId, VoidCallback open) => _fileMenus[patchId] = open;

  void unregisterFileMenu(String patchId, VoidCallback open) {
    if (_fileMenus[patchId] == open) _fileMenus.remove(patchId);
  }

  void setActivePane(String patchId) => _activePane = patchId;

  /// Opens the "Ir a archivo" menu of the active pane (or the first visible
  /// one). False when no visible pane has files to list.
  bool openFileMenu() {
    final id = _visible.contains(_activePane) && _fileMenus.containsKey(_activePane)
        ? _activePane
        : _visible.where(_fileMenus.containsKey).firstOrNull;
    final open = id == null ? null : _fileMenus[id];
    if (open == null) return false;
    open();
    return true;
  }

  void deleteComment(String id) {
    review.comments.removeWhere((c) => c.id == id);
    _commentsVersion++;
    _changed();
  }

  // -------------------------------------------------------- side panels

  void setContext(String md) {
    review.contextMarkdown = md;
    _scheduleSave();
  }

  void setNotes(String md) {
    review.notesMarkdown = md;
    _scheduleSave();
  }

  // ------------------------------------------------------- "Archivos" folder

  /// Folder shown in the "Archivos" tab (null = none chosen yet).
  String? get folder => review.folder;

  /// Sets (or, with null, clears) the folder of the "Archivos" tab.
  void setFolder(String? path) {
    final p = (path == null || path.trim().isEmpty) ? null : path.trim();
    if (p == review.folder) return;
    review.folder = p;
    // Its files are gone: closing them goes back to what was under them.
    _dropFiles();
    _changed();
  }

  /// Patch id of the [LineKey]s of the opened file's lines (search matches):
  /// `(fileSearchId, 0, 0, line index)`.
  static const String fileSearchId = '\u0000file';

  /// The file of the folder shown instead of the diff, if it is on screen.
  String? get openedFile => switch (page) {
    FilePage(:final path) => path,
    _ => null,
  };

  /// Paths of the files open in tabs, in tab order.
  List<String> get openFiles => [for (final f in _files) f.path];

  _OpenFile? _fileTab(String? path) {
    for (final f in _files) {
      if (f.path == path) return f;
    }
    return null;
  }

  /// Content of [openedFile], once read (null while loading or with no file
  /// on screen).
  ViewedFile? get openedContent => _fileTab(openedFile)?.content;

  /// Identifies what [openedFile] shows: differs between tabs and changes
  /// every time a file is opened (also the same one: it is re-read).
  int get openedFileVersion => _fileTab(openedFile)?.version ?? 0;

  /// Shows [path] in the workspace instead of the diff (over the references
  /// panel or the diagrams, which closing the files goes back to), in a new
  /// tab after the current one. If it already has a tab, shows it and
  /// re-reads the file.
  void openFile(String path) {
    var f = _fileTab(path);
    if (f == null) {
      f = _OpenFile(path);
      final current = _files.indexWhere((x) => x.path == _filePagePath);
      _files.insert(current < 0 ? _files.length : current + 1, f);
    }
    _showFile(f, reload: true);
  }

  /// Shows the tab of [path], as it was left.
  void selectFile(String path) {
    final f = _fileTab(path);
    if (f != null && openedFile != path) _showFile(f);
  }

  /// Closes the tab of [path]. If it was the current one, the tab next to it
  /// takes its place; closing the last one goes back to what was showing
  /// before the files were opened.
  void closeFile(String path) {
    final i = _files.indexWhere((f) => f.path == path);
    if (i < 0) return;
    _files.removeAt(i);
    if (_files.isEmpty) {
      _close((p) => p is FilePage);
    } else if (openedFile == path) {
      _showFile(_files[math.min(i, _files.length - 1)]);
    } else {
      notifyListeners();
    }
  }

  /// Closes every tab, back to what was showing before the files.
  void closeAllFiles() {
    _files.clear();
    _close((p) => p is FilePage);
  }

  /// The current tab, even if another view covers the files.
  String? get _filePagePath => _pages.opened.whereType<FilePage>().firstOrNull?.path;

  void _showFile(_OpenFile f, {bool reload = false}) {
    _showPage(FilePage(f.path));
    _pendingFileLine = null;
    if (reload || f.content == null) _readFile(f);
    notifyListeners();
  }

  void _readFile(_OpenFile f) {
    f.content = null;
    final version = f.version = ++_fileVersions;
    readViewedFile(f.path, highlight: highlight).then((c) {
      if (_disposed || version != f.version || !_files.contains(f)) return;
      f.content = c;
      notifyListeners();
    });
  }

  /// Frees the contents when the files are no longer in the history (e.g.
  /// after jumping into the diff). The tabs stay, and are read again when
  /// shown.
  void _releaseFiles() {
    if (_filePagePath != null) return;
    for (final f in _files) {
      f.content = null;
    }
  }

  /// Forgets the tabs: their folder is gone.
  void _dropFiles() {
    _files.clear();
    _pages.removeWhere((v) => v is FilePage);
    _pendingFileLine = null;
  }

  /// Scrolls the opened file to [line] (0-based) / [column] if off screen.
  void revealFileLine(int line, [int column = 0]) {
    if (openedFile == null) return;
    _pendingFileLine = (line, column);
    notifyListeners();
  }

  (int, int)? takeFileLine() {
    final l = _pendingFileLine;
    _pendingFileLine = null;
    return l;
  }

  /// Goes to a search match: a line of the opened file or of a patch.
  void revealMatch(LineKey k, {int column = 0}) =>
      k.$1 == fileSearchId ? revealFileLine(k.$4, column) : reveal(k, ifNeeded: true);

  void toggleLeft() {
    leftOpen = !leftOpen;
    notifyListeners();
  }

  void openLeftTab(int tab) {
    leftTab = tab;
    leftOpen = true;
    notifyListeners();
  }

  /// Opens the left panel on [tab]; if it is already showing it, closes it.
  void toggleLeftTab(int tab) {
    if (leftOpen && leftTab == tab) {
      leftOpen = false;
      notifyListeners();
    } else {
      openLeftTab(tab);
    }
  }

  void setLeftTab(int tab) {
    leftTab = tab;
    notifyListeners();
  }

  void toggleRight() {
    rightOpen = !rightOpen;
    notifyListeners();
  }

  void rename(String title) {
    if (title.trim().isEmpty) return;
    review.title = title.trim();
    _changed();
  }

  // ------------------------------------------------------- external changes

  /// Merges a version of this review written by another process (e.g. the
  /// MCP server) into the open one: comments, patches, labels, notes… show up
  /// without reopening it, and unsaved local edits are kept.
  void applyExternal(Review fresh) {
    final viewedBefore = Set.of(review.viewedFiles);
    final diagramsBefore = {for (final d in review.diagrams) d.id: d.updatedAt};
    final folderBefore = review.folder;
    mergeReviewInto(review, _base, fresh);
    // A folder chosen elsewhere (e.g. by an agent) is shown right away.
    if (review.folder != folderBefore) {
      _dropFiles();
    }
    if (review.folder != null && review.folder != folderBefore) {
      leftTab = tabFiles;
      leftOpen = true;
    }
    // A diagram added or changed elsewhere (e.g. by Claude) is brought to
    // the front, so it shows up as soon as the view is opened.
    ReviewDiagram? touched;
    for (final d in review.diagrams) {
      final before = diagramsBefore[d.id];
      if (before == null || d.updatedAt.isAfter(before)) touched = d;
    }
    if (touched != null) _selectedDiagramId = touched.id;
    _base = ReviewSnapshot.of(fresh);
    _syncPatches();
    _syncViewedCollapse(viewedBefore);
    _commentsVersion++;
    _layoutCache.clear();
    notifyListeners();
  }

  /// Parses added / changed patches and forgets removed ones.
  void _syncPatches() {
    final ids = {for (final p in review.patches) p.id};
    _models.removeWhere((id, _) => !ids.contains(id));
    _collapsed.removeWhere((id, _) => !ids.contains(id));
    _collapsedInit.removeWhere((id) => !ids.contains(id));
    _hiddenCards.removeWhere((k) => !ids.contains(k.$1));
    _visible.removeWhere((id) => !ids.contains(id));
    for (final p in review.patches) {
      final m = _models[p.id];
      if (m == null) {
        if (!_parsing.containsKey(p.id)) _parse(p);
      } else if (m.entry.raw != p.raw) {
        _models.remove(p.id);
        _parse(p);
      } else {
        m.entry = p;
      }
    }
    if (_visible.isEmpty && review.patches.isNotEmpty) _visible.add(review.patches.first.id);
  }

  /// Files marked / unmarked as viewed elsewhere collapse / expand here too.
  void _syncViewedCollapse(Set<String> before) {
    final now = review.viewedFiles;
    if (now.length == before.length && now.containsAll(before)) return;
    for (final m in _models.values) {
      final s = _collapsed.putIfAbsent(m.id, () => {});
      for (var f = 0; f < m.parsed.files.length; f++) {
        final key = Review.viewedKey(m.id, m.parsed.files[f].path);
        final was = before.contains(key), is_ = now.contains(key);
        if (is_ && !was) s.add(f);
        if (was && !is_) s.remove(f);
      }
    }
  }

  // ----------------------------------------------------------- persistence

  void _changed() {
    notifyListeners();
    _scheduleSave();
  }

  void _scheduleSave() {
    review.updatedAt = DateTime.now();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), _save);
  }

  Future<void> _save() async {
    // Someone else wrote the file since we last synced: merge before saving so
    // their changes aren't overwritten (the watcher may not have fired yet).
    if (await repo.changedOnDisk(review.id)) {
      final fresh = await repo.load(review.id);
      if (fresh != null && !_disposed) applyExternal(fresh);
    }
    await repo.save(review);
    _base = ReviewSnapshot.of(review);
    onSaved?.call();
  }

  Future<void> flush() async {
    if (_saveTimer?.isActive ?? false) {
      _saveTimer!.cancel();
      await _save();
    }
  }

  bool isParsing(String id) => _parsing.containsKey(id);

  @override
  void dispose() {
    _disposed = true;
    _external?.cancel();
    _flashTimer?.cancel();
    if (_saveTimer?.isActive ?? false) {
      _saveTimer!.cancel();
      repo.save(review);
    }
    super.dispose();
  }
}

/// An inline comment card: (patchId, file path, comment id).
typedef CommentCardKey = (String, String, String);

/// A file of the folder open in a tab.
class _OpenFile {
  _OpenFile(this.path);
  final String path;
  int version = 0;

  /// Null while loading, or when released (see `_releaseFiles`).
  ViewedFile? content;
}

class _LayoutCacheEntry {
  _LayoutCacheEntry(this.mode, this.fontSize, this.commentsVersion, this.commentWidth, this.layout);
  final DiffMode mode;
  final double fontSize;
  final int commentsVersion;
  final double commentWidth;
  final DiffLayout layout;
  Set<LineKey>? commented;
}
