/// Undo and redo over immutable documents.
class History<T extends Object> {
  History([this._present]);

  static const _maxSteps = 50;

  final List<T> _past = [];
  final List<T> _future = [];
  T? _present;
  String? _gesture;

  T? get present => _present;
  bool get canUndo => _past.isNotEmpty;
  bool get canRedo => _future.isNotEmpty;

  /// True between the first edit of a gesture and [commit].
  bool get inGesture => _gesture != null;

  /// Everything undo or redo can still reach, for dropping unused images.
  Iterable<T> get reachable => [..._past, ?_present, ..._future];

  /// Records an edit. Edits in a row with the same [gesture] (a slider drag, one brush stroke,
  /// typing in one field) are a single undo step until [commit].
  void update(T next, [String? gesture]) {
    final present = _present;
    if (identical(next, present)) return;
    final joins = gesture != null && gesture == _gesture;
    _gesture = gesture;
    if (!joins && present != null) {
      _past.add(present);
      if (_past.length > _maxSteps) _past.removeAt(0);
    }
    _present = next;
    _future.clear();
  }

  void commit() => _gesture = null;

  /// Drops the gesture in progress as if it never started.
  void cancelGesture() {
    if (_gesture == null) return;
    _gesture = null;
    if (_past.isNotEmpty) _present = _past.removeLast();
  }

  void undo() {
    _gesture = null;
    final present = _present;
    if (_past.isEmpty || present == null) return;
    _future.insert(0, present);
    _present = _past.removeLast();
  }

  void redo() {
    _gesture = null;
    final present = _present;
    if (_future.isEmpty || present == null) return;
    _past.add(present);
    _present = _future.removeAt(0);
  }

  void reset(T value) {
    _gesture = null;
    _past.clear();
    _future.clear();
    _present = value;
  }
}
