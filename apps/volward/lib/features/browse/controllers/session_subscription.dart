/// Owns one source subscription; changing sources always retires the old one.
/// replace and listen are separate to preserve composition's initialization order.
class SessionSubscription<T> {
  SessionSubscription({
    required this.add,
    required this.remove,
    required this.listener,
  });
  final void Function(T source, void Function() listener) add;
  final void Function(T source, void Function() listener) remove;
  final void Function() listener;
  T? _current;
  bool _listening = false;
  T get current => _current as T;
  T? get currentOrNull => _current;
  void replace(T source) {
    _detach();
    _current = source;
  }

  void listen() {
    if (!_listening) {
      add(current, listener);
      _listening = true;
    }
  }

  void _detach() {
    if (_listening) {
      remove(current, listener);
      _listening = false;
    }
  }

  void dispose() {
    _detach();
    _current = null;
  }
}
