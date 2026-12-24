/// What the workspace shows: the diff (always at the bottom of the history)
/// or one of the views opened over it. Closing one goes back to the view
/// that was showing before it was opened.
sealed class WorkspacePage {
  const WorkspacePage();
}

/// The patches (the root of the history; never removed).
class DiffPage extends WorkspacePage {
  const DiffPage();
}

/// The files of the "Archivos" folder open in tabs, in place of the diff;
/// [path] is the tab on screen.
class FilePage extends WorkspacePage {
  const FilePage(this.path);
  final String path;
}

/// The references panel of a comment, over the diff.
class ReferencesPage extends WorkspacePage {
  const ReferencesPage(this.commentId);
  final String commentId;
}

/// The "Diagramas" view, over the diff.
class DiagramsPage extends WorkspacePage {
  const DiagramsPage();
}

/// The "Finalizar review" screen (replaces the whole workspace).
class FinalizePage extends WorkspacePage {
  const FinalizePage();
}

/// Back-stack of the views opened over a root view. At most one view of each
/// kind (runtime type) is in it: opening a kind that is already there moves
/// it to the top with its new value, so going back never lands on a stale
/// copy and the history stays as short as the number of kinds.
class ViewHistory<T extends Object> {
  ViewHistory(this.root);

  /// The view at the bottom; [back] never goes past it.
  final T root;
  final List<T> _stack = [];

  /// The view on screen.
  T get current => _stack.isEmpty ? root : _stack.last;

  /// The views opened over [root], oldest first.
  List<T> get opened => List.unmodifiable(_stack);

  bool get isAtRoot => _stack.isEmpty;

  /// Shows [view] over the current one. Opening the root clears the history.
  void open(T view) {
    if (view.runtimeType == root.runtimeType) {
      _stack.clear();
      return;
    }
    _stack
      ..removeWhere((v) => v.runtimeType == view.runtimeType)
      ..add(view);
  }

  /// Back to the view under the current one. False when already at [root].
  bool back() {
    if (_stack.isEmpty) return false;
    _stack.removeLast();
    return true;
  }

  /// Takes out the views [test] matches, wherever they are (e.g. a file of a
  /// folder that was closed). True when something was removed.
  bool removeWhere(bool Function(T view) test) {
    final before = _stack.length;
    _stack.removeWhere(test);
    return _stack.length != before;
  }

  /// Back to [root], forgetting everything opened over it.
  void reset() => _stack.clear();
}
